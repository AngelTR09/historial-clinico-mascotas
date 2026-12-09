# Borde: la web estática en S3 privado (OAC) y la API detrás de UNA sola distribución de
# CloudFront con HTTPS, en el dominio propio (variable dominio) o en el de CloudFront.
#   /api/public/*  -> ALB, con caché corta (ficha pública, RNF 02)
#   /api/*         -> ALB, sin caché (el prefijo /api se quita en el borde)
#   resto          -> S3 (SPA)
# La web se construye con VITE_API_URL=/api.

data "aws_caller_identity" "actual" {}

# Políticas gestionadas por AWS, buscadas por nombre: un nombre inexistente falla en el plan. Con
# identificadores escritos a mano, uno mal copiado solo fallaba al crear la distribución (CreateDistribution:
# NoSuchCachePolicy) y dejaba el apply a medias.
data "aws_cloudfront_cache_policy" "optimizada" {
  name = "Managed-CachingOptimized"
}

data "aws_cloudfront_cache_policy" "deshabilitada" {
  name = "Managed-CachingDisabled"
}

data "aws_cloudfront_origin_request_policy" "todo_menos_host" {
  name = "Managed-AllViewerExceptHostHeader"
}

# Mismas cabeceras que la política gestionada SecurityHeadersPolicy, escritas aquí para que queden a la vista.
resource "aws_cloudfront_response_headers_policy" "seguras" {
  name    = "${var.nombre_proyecto}-cabeceras-seguras"
  comment = "HSTS, nosniff, X-Frame-Options, Referrer-Policy y X-XSS-Protection"

  security_headers_config {
    strict_transport_security {
      access_control_max_age_sec = 31536000
      include_subdomains         = true
      preload                    = true
      override                   = true
    }
    content_type_options {
      override = true
    }
    frame_options {
      frame_option = "SAMEORIGIN"
      override     = false
    }
    referrer_policy {
      referrer_policy = "strict-origin-when-cross-origin"
      override        = false
    }
    xss_protection {
      mode_block = true
      protection = true
      override   = false
    }
  }
}

locals {
  cache_optimizada       = data.aws_cloudfront_cache_policy.optimizada.id
  cache_deshabilitada    = data.aws_cloudfront_cache_policy.deshabilitada.id
  origen_todo_menos_host = data.aws_cloudfront_origin_request_policy.todo_menos_host.id
}

resource "aws_s3_bucket" "web" {
  force_destroy = var.forzar_borrado
  #checkov:skip=CKV_AWS_144:Sin replicacion: el build se regenera desde el repositorio
  #checkov:skip=CKV_AWS_145:SSE-S3 basta: son archivos estaticos publicos; con KMS el OAC exigiria permisos extra en la clave
  bucket = "${var.nombre_proyecto}-web-${data.aws_caller_identity.actual.account_id}"

  tags = var.etiquetas_comunes
}

# CloudFront es el único lector, pero quien publica la web escribe en este bucket: el log deja constancia de
# quién cambió o borró un archivo del sitio.
resource "aws_s3_bucket_logging" "web" {
  bucket        = aws_s3_bucket.web.id
  target_bucket = var.id_bucket_logs
  target_prefix = "web/"
}

resource "aws_s3_bucket_versioning" "web" {
  bucket = aws_s3_bucket.web.id

  versioning_configuration {
    status = "Enabled"
  }
}

# aws-s3-encryption-customer-key: Son archivos estáticos públicos del build: con KMS propia el OAC de CloudFront exigiría permisos extra en la clave. SSE-S3 basta.
#tfsec:ignore:aws-s3-encryption-customer-key
resource "aws_s3_bucket_server_side_encryption_configuration" "web" {
  bucket = aws_s3_bucket.web.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "web" {
  bucket                  = aws_s3_bucket.web.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "web" {
  bucket = aws_s3_bucket.web.id

  rule {
    id     = "expirar-versiones-antiguas"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = 30
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  depends_on = [aws_s3_bucket_versioning.web]
}

resource "aws_cloudfront_origin_access_control" "web" {
  name                              = "${var.nombre_proyecto}-web"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

# Reescribe las rutas de la SPA (/pets/123, /p/abc) a /index.html. Solo en el
# comportamiento por defecto: así los 404 de la API siguen siendo 404 con JSON.
resource "aws_cloudfront_function" "spa" {
  name    = "${var.nombre_proyecto}-spa"
  runtime = "cloudfront-js-2.0"
  publish = true
  comment = "Rutas de la SPA a index.html"
  code    = <<-JS
    function handler(event) {
      var solicitud = event.request;
      if (solicitud.uri.indexOf('.') === -1) {
        solicitud.uri = '/index.html';
      }
      return solicitud;
    }
  JS
}

# El front llama a /api/...; la API no conoce ese prefijo.
resource "aws_cloudfront_function" "quitar_prefijo_api" {
  name    = "${var.nombre_proyecto}-quitar-prefijo-api"
  runtime = "cloudfront-js-2.0"
  publish = true
  comment = "Quita /api antes de llegar al ALB"
  code    = <<-JS
    function handler(event) {
      var solicitud = event.request;
      solicitud.uri = solicitud.uri.replace(/^\/api/, '') || '/';
      return solicitud;
    }
  JS
}

# Ficha pública: caché de 30 s. Los GET se absorben en CloudFront; los POST (contacto) no se cachean.
resource "aws_cloudfront_cache_policy" "ficha_publica" {
  name        = "${var.nombre_proyecto}-ficha-publica"
  comment     = "Ficha publica por QR: cache corta"
  default_ttl = 30
  min_ttl     = 0
  max_ttl     = 60

  parameters_in_cache_key_and_forwarded_to_origin {
    enable_accept_encoding_gzip   = true
    enable_accept_encoding_brotli = true

    cookies_config {
      cookie_behavior = "none"
    }

    headers_config {
      header_behavior = "none"
    }

    query_strings_config {
      query_string_behavior = "none"
    }
  }
}

# Con dominio y WAF habilitados se cumplen estas reglas. Sin ellos (valor por defecto mientras el equipo no tenga
# dominio ni apruebe el costo del WAF) quedan omitidas con ese motivo.
# aws-cloudfront-use-secure-tls-policy: sin dominio propio, el certificado por defecto de CloudFront no permite fijar la versión mínima de TLS; con dominio se fija TLSv1.2_2021.
#tfsec:ignore:aws-cloudfront-use-secure-tls-policy
resource "aws_cloudfront_distribution" "principal" {
  #checkov:skip=CKV2_AWS_42:El certificado propio se usa cuando hay dominio (variable dominio, docs/adr/0002); sin el no hay certificado ACM posible
  #checkov:skip=CKV_AWS_174:TLSv1.2_2021 se fija cuando hay dominio (docs/adr/0002); el certificado por defecto de CloudFront no permite fijarlo
  #checkov:skip=CKV_AWS_68:El WAF se asocia con habilitar_waf=true, pendiente de aprobar su costo (docs/adr/0002)
  #checkov:skip=CKV2_AWS_47:El Web ACL del modulo waf incluye AWSManagedRulesKnownBadInputsRuleSet; Checkov no lo sigue porque llega por variable y es opcional
  #checkov:skip=CKV_AWS_310:Sin origen de respaldo: la disponibilidad la da el ALB en dos zonas
  #checkov:skip=CKV_AWS_374:Sin restriccion geografica: los dueños pueden consultar desde cualquier pais
  enabled             = true
  is_ipv6_enabled     = true
  comment             = "${var.nombre_proyecto}: web y API"
  default_root_object = "index.html"
  price_class         = var.clase_de_precio
  web_acl_id          = var.arn_waf
  aliases             = var.dominio == "" ? [] : [var.dominio]

  # Registro estándar (CKV_AWS_86): una línea por solicitud que llega al borde, incluidas las que
  # CloudFront responde desde su caché y nunca llegan al ALB ni a la API. Sin cookies: no hacen falta
  # para investigar un incidente y pueden llevar datos de sesión.
  logging_config {
    bucket          = var.dominio_bucket_logs_cloudfront
    prefix          = "cloudfront/"
    include_cookies = false
  }

  origin {
    origin_id                = "web"
    domain_name              = aws_s3_bucket.web.bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.web.id
  }

  origin {
    origin_id   = "api"
    domain_name = var.dominio == "" ? var.dns_alb : var.nombre_origen

    custom_origin_config {
      http_port              = 80
      https_port             = 443
      origin_protocol_policy = var.dominio == "" ? "http-only" : "https-only"
      origin_ssl_protocols   = ["TLSv1.2"]
    }
  }

  default_cache_behavior {
    target_origin_id           = "web"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD", "OPTIONS"]
    cached_methods             = ["GET", "HEAD"]
    compress                   = true
    cache_policy_id            = local.cache_optimizada
    response_headers_policy_id = aws_cloudfront_response_headers_policy.seguras.id

    function_association {
      event_type   = "viewer-request"
      function_arn = aws_cloudfront_function.spa.arn
    }
  }

  ordered_cache_behavior {
    path_pattern               = "/api/public/*"
    target_origin_id           = "api"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
    cached_methods             = ["GET", "HEAD"]
    compress                   = true
    cache_policy_id            = aws_cloudfront_cache_policy.ficha_publica.id
    origin_request_policy_id   = local.origen_todo_menos_host
    response_headers_policy_id = aws_cloudfront_response_headers_policy.seguras.id

    function_association {
      event_type   = "viewer-request"
      function_arn = aws_cloudfront_function.quitar_prefijo_api.arn
    }
  }

  ordered_cache_behavior {
    path_pattern               = "/api/*"
    target_origin_id           = "api"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
    cached_methods             = ["GET", "HEAD"]
    compress                   = true
    cache_policy_id            = local.cache_deshabilitada
    origin_request_policy_id   = local.origen_todo_menos_host
    response_headers_policy_id = aws_cloudfront_response_headers_policy.seguras.id

    function_association {
      event_type   = "viewer-request"
      function_arn = aws_cloudfront_function.quitar_prefijo_api.arn
    }
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    cloudfront_default_certificate = var.dominio == "" ? true : null
    acm_certificate_arn            = var.dominio == "" ? null : var.arn_certificado
    ssl_support_method             = var.dominio == "" ? null : "sni-only"
    minimum_protocol_version       = var.dominio == "" ? null : "TLSv1.2_2021"
  }

  tags = var.etiquetas_comunes
}

# Solo esta distribución puede leer el bucket de la web; y siempre con TLS.
resource "aws_s3_bucket_policy" "web" {
  bucket = aws_s3_bucket.web.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "LecturaSoloDesdeCloudFront"
        Effect    = "Allow"
        Principal = { Service = "cloudfront.amazonaws.com" }
        Action    = "s3:GetObject"
        Resource  = "${aws_s3_bucket.web.arn}/*"
        Condition = { StringEquals = { "AWS:SourceArn" = aws_cloudfront_distribution.principal.arn } }
      },
      {
        Sid       = "SoloConTLS"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [aws_s3_bucket.web.arn, "${aws_s3_bucket.web.arn}/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      },
    ]
  })

  depends_on = [aws_s3_bucket_public_access_block.web]
}

# La subida de evidencias es por URL firmada directo a S3 desde el navegador: el bucket
# debe aceptar PUT desde el origen de la web (este módulo es el que conoce ese dominio).
resource "aws_s3_bucket_cors_configuration" "evidencias" {
  bucket = var.nombre_bucket_evidencias

  cors_rule {
    allowed_methods = ["PUT"]
    allowed_origins = ["https://${var.dominio == "" ? aws_cloudfront_distribution.principal.domain_name : var.dominio}"]
    allowed_headers = ["*"]
    max_age_seconds = 3000
  }
}

# Avisos de eventos del bucket hacia EventBridge: no cuesta nada y deja los eventos disponibles para quien los quiera
# consumir mañana. Hoy ninguna regla los escucha.
resource "aws_s3_bucket_notification" "web" {
  bucket      = aws_s3_bucket.web.id
  eventbridge = true
}
