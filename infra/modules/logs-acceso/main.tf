# Bucket destino de los logs de acceso. Según lo que se le encienda, recibe:
#   - los logs de acceso de S3 (CKV_AWS_18): cada lectura, escritura o borrado sobre un bucket origen, con
#     quién lo hizo, desde dónde y cuándo. Es la evidencia cuando alguien entra con credenciales de AWS y
#     no por la API (lo que pasa por la API ya lo registra audit_log, RN 9);
#   - los logs de acceso del ALB (CKV_AWS_91), bajo el prefijo `alb/`;
#   - los logs de flujo de la VPC (CKV2_AWS_11), bajo el prefijo `vpc/`;
#   - los logs estándar de CloudFront (CKV_AWS_86), bajo el prefijo `cloudfront/`.
#
# Lo que impone S3 para entregar los logs (documentación de AWS, "Enabling Amazon S3 server access logging"):
#   - destino en la misma región y cuenta que el origen;
#   - cifrado por defecto SSE-S3: a un bucket con SSE-KMS por defecto los logs no llegan;
#   - con las ACL desactivadas, una política que permita s3:PutObject al servicio logging.s3.amazonaws.com.
# Los logs de acceso de S3, del ALB y de CloudFront no tienen costo propio: solo se paga su almacenamiento, y
# la regla de ciclo de vida los expira. Los de flujo de la VPC sí cobran la entrega por GB.
#
# El ALB y los logs de flujo escriben con una política de bucket. CloudFront no: su registro estándar
# escribe con una ACL, así que el bucket que lo recibe no puede tener las ACL desactivadas. Por eso
# CloudFront va en una instancia aparte de este módulo y los demás buckets siguen sin ACL.

data "aws_caller_identity" "actual" {}

data "aws_region" "actual" {}

# Cuenta de AWS desde la que Elastic Load Balancing entrega los logs en esta región.
data "aws_elb_service_account" "actual" {}

# Usuario canónico con el que CloudFront entrega su registro estándar (awslogsdelivery).
data "aws_cloudfront_log_delivery_canonical_user_id" "actual" {}

data "aws_canonical_user_id" "actual" {}

locals {
  cuenta        = data.aws_caller_identity.actual.account_id
  nombre_bucket = "${var.nombre_proyecto}-logs-${var.proposito}-${local.cuenta}"

  # Solo el servicio de logs de S3 escribe, y solo en nombre de los buckets origen de esta cuenta.
  sentencias_s3 = length(var.arns_buckets_origen) == 0 ? [] : [{
    Sid       = "EntregaDeLogsDeAcceso"
    Effect    = "Allow"
    Principal = { Service = "logging.s3.amazonaws.com" }
    Action    = "s3:PutObject"
    Resource  = "${aws_s3_bucket.logs.arn}/*"
    Condition = {
      ArnLike      = { "aws:SourceArn" = var.arns_buckets_origen }
      StringEquals = { "aws:SourceAccount" = local.cuenta }
    }
  }]

  # El ALB escribe solo bajo su prefijo y solo en la carpeta de esta cuenta.
  sentencias_alb = var.registrar_alb ? [{
    Sid       = "EntregaDeLogsDelALB"
    Effect    = "Allow"
    Principal = { AWS = data.aws_elb_service_account.actual.arn }
    Action    = "s3:PutObject"
    Resource  = "${aws_s3_bucket.logs.arn}/alb/AWSLogs/${local.cuenta}/*"
  }] : []

  # Los logs de flujo los entrega el servicio de entrega de logs, que antes de escribir revisa la ACL del bucket.
  condicion_entrega = {
    StringEquals = { "aws:SourceAccount" = local.cuenta }
    ArnLike      = { "aws:SourceArn" = "arn:aws:logs:${data.aws_region.actual.name}:${local.cuenta}:*" }
  }

  sentencias_vpc = [for sentencia in [
    {
      Sid       = "EntregaDeLogsDeFlujo"
      Effect    = "Allow"
      Principal = { Service = "delivery.logs.amazonaws.com" }
      Action    = "s3:PutObject"
      Resource  = "${aws_s3_bucket.logs.arn}/vpc/AWSLogs/${local.cuenta}/*"
      Condition = merge(local.condicion_entrega, {
        StringEquals = { "aws:SourceAccount" = local.cuenta, "s3:x-amz-acl" = "bucket-owner-full-control" }
      })
    },
    {
      Sid       = "RevisionDeLaEntregaDeLogsDeFlujo"
      Effect    = "Allow"
      Principal = { Service = "delivery.logs.amazonaws.com" }
      Action    = ["s3:GetBucketAcl", "s3:ListBucket"]
      Resource  = aws_s3_bucket.logs.arn
      Condition = local.condicion_entrega
    },
  ] : sentencia if var.registrar_vpc]
}

# aws-s3-enable-bucket-logging: Es el bucket destino de los logs: registrarse a sí mismo crea un ciclo infinito de entregas.
#tfsec:ignore:aws-s3-enable-bucket-logging
resource "aws_s3_bucket" "logs" { # NOSONAR Es el destino de los logs: registrarse a sí mismo crea un ciclo infinito de entregas (documentación de AWS)
  #checkov:skip=CKV_AWS_18:Es el bucket destino de los logs de acceso: registrar sus propios accesos en si mismo genera un ciclo infinito de entregas (documentacion de AWS)
  #checkov:skip=CKV_AWS_145:S3 solo entrega logs de acceso a buckets con SSE-S3; con SSE-KMS por defecto los logs no llegan (documentacion de AWS)
  #checkov:skip=CKV_AWS_144:Sin replicacion entre regiones: los logs de acceso son evidencia operativa con expiracion, no datos del negocio; alcance del PMV
  #checkov:skip=CKV2_AWS_62:Sin notificaciones de eventos: nadie consume los logs en linea, se consultan ante un incidente
  bucket        = local.nombre_bucket
  force_destroy = var.forzar_borrado

  tags = var.etiquetas_comunes
}

resource "aws_s3_bucket_versioning" "logs" {
  bucket = aws_s3_bucket.logs.id

  versioning_configuration {
    status = "Enabled"
  }
}

# aws-s3-encryption-customer-key: S3 solo entrega logs de acceso a buckets con SSE-S3; con SSE-KMS por defecto no llegan.
#tfsec:ignore:aws-s3-encryption-customer-key
resource "aws_s3_bucket_server_side_encryption_configuration" "logs" {
  bucket = aws_s3_bucket.logs.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "logs" {
  bucket                  = aws_s3_bucket.logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Sin ACL: el dueño del bucket es dueño de todos los objetos y el acceso lo decide solo la política.
# La excepción es el bucket que recibe a CloudFront, que necesita las ACL activas para poder escribir.
resource "aws_s3_bucket_ownership_controls" "logs" {
  #checkov:skip=CKV2_AWS_65:Las ACL solo se activan en la instancia que recibe el registro estandar de CloudFront, que escribe con una ACL y no con una politica (documentacion de AWS); en las demas el valor es BucketOwnerEnforced
  bucket = aws_s3_bucket.logs.id

  rule {
    object_ownership = var.registrar_cloudfront ? "BucketOwnerPreferred" : "BucketOwnerEnforced"
  }
}

# Permiso de escritura para CloudFront. Se escribe completo (el dueño y CloudFront) porque una ACL
# reemplaza a la anterior: sin el primer permiso el dueño perdería el control del bucket.
resource "aws_s3_bucket_acl" "cloudfront" {
  count = var.registrar_cloudfront ? 1 : 0

  bucket = aws_s3_bucket.logs.id

  access_control_policy {
    owner {
      id = data.aws_canonical_user_id.actual.id
    }

    grant {
      permission = "FULL_CONTROL"

      grantee {
        type = "CanonicalUser"
        id   = data.aws_canonical_user_id.actual.id
      }
    }

    grant {
      permission = "FULL_CONTROL"

      grantee {
        type = "CanonicalUser"
        id   = data.aws_cloudfront_log_delivery_canonical_user_id.actual.id
      }
    }
  }

  lifecycle {
    precondition {
      condition     = length(var.arns_buckets_origen) == 0 && !var.registrar_alb && !var.registrar_vpc
      error_message = "El bucket de CloudFront tiene las ACL activas: no se mezcla con los demás orígenes."
    }
  }

  depends_on = [aws_s3_bucket_ownership_controls.logs, aws_s3_bucket_public_access_block.logs]
}

resource "aws_s3_bucket_lifecycle_configuration" "logs" {
  bucket = aws_s3_bucket.logs.id

  rule {
    id     = "expirar-logs-de-acceso"
    status = "Enabled"

    filter {}

    expiration {
      days = var.dias_retencion
    }

    noncurrent_version_expiration {
      noncurrent_days = 7
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  depends_on = [aws_s3_bucket_versioning.logs]
}

resource "aws_s3_bucket_policy" "logs" {
  bucket = aws_s3_bucket.logs.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(local.sentencias_s3, local.sentencias_alb, local.sentencias_vpc, [
      {
        Sid       = "SoloConTLS"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [aws_s3_bucket.logs.arn, "${aws_s3_bucket.logs.arn}/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      },
    ])
  })

  depends_on = [aws_s3_bucket_public_access_block.logs, aws_s3_bucket_ownership_controls.logs]
}
