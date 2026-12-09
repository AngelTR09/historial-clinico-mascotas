mock_provider "aws" {}

variables {
  id_bucket_logs                 = "hcm-logs-datos-123456789012"
  dominio_bucket_logs_cloudfront = "hcm-logs-borde-123456789012.s3.amazonaws.com"
  dns_alb                        = "hcm-alb-123.us-east-1.elb.amazonaws.com"
  nombre_bucket_evidencias       = "hcm-evidencias-123456789012"
}

run "https_obligatorio_api_sin_cache_y_ficha_con_cache_corta" {
  command = plan

  assert {
    condition     = aws_cloudfront_distribution.principal.default_cache_behavior[0].viewer_protocol_policy == "redirect-to-https"
    error_message = "Todo el tráfico debe ir por HTTPS (RNF 18 del plan de seguridad)."
  }

  assert {
    condition     = aws_cloudfront_cache_policy.ficha_publica.default_ttl == 30 && aws_cloudfront_cache_policy.ficha_publica.max_ttl <= 60
    error_message = "La ficha pública se cachea como máximo 60 s."
  }

  assert {
    condition     = length(aws_cloudfront_distribution.principal.ordered_cache_behavior) == 2
    error_message = "Debe haber un comportamiento para la ficha pública y otro para el resto de la API."
  }

  assert {
    condition     = alltrue([for x in [aws_s3_bucket_public_access_block.web.block_public_acls, aws_s3_bucket_public_access_block.web.block_public_policy, aws_s3_bucket_public_access_block.web.restrict_public_buckets] : x])
    error_message = "El bucket de la web debe ser privado: solo CloudFront lo lee."
  }
}

run "no_fuerza_el_borrado_por_defecto" {
  command = plan

  assert {
    condition     = aws_s3_bucket.web.force_destroy == false
    error_message = "Por defecto el destroy no debe borrar con contenido: solo dev lo activa."
  }
}

run "dev_puede_forzar_el_borrado" {
  command = plan

  variables {
    forzar_borrado = true
  }

  assert {
    condition     = aws_s3_bucket.web.force_destroy == true
    error_message = "Con forzar_borrado el destroy debe poder borrar con contenido (dev)."
  }
}

run "sin_dominio_ni_waf_todo_sigue_igual" {
  command = plan

  assert {
    condition     = aws_cloudfront_distribution.principal.viewer_certificate[0].cloudfront_default_certificate && length(coalesce(aws_cloudfront_distribution.principal.aliases, [])) == 0 && anytrue([for o in aws_cloudfront_distribution.principal.origin : try(o.custom_origin_config[0].origin_protocol_policy == "http-only" && o.domain_name == var.dns_alb, false)])
    error_message = "Por defecto: certificado de CloudFront y origen HTTP por el DNS del ALB."
  }
}

run "con_dominio_tls_minimo_y_origen_https" {
  command = plan

  variables {
    dominio         = "dev.ejemplo.test"
    arn_certificado = "arn:aws:acm:us-east-1:123456789012:certificate/abc"
    nombre_origen   = "origen.dev.ejemplo.test"
    arn_waf         = "arn:aws:wafv2:us-east-1:123456789012:global/webacl/hcm/abc"
  }

  assert {
    condition     = toset(aws_cloudfront_distribution.principal.aliases) == toset(["dev.ejemplo.test"]) && aws_cloudfront_distribution.principal.viewer_certificate[0].minimum_protocol_version == "TLSv1.2_2021" && aws_cloudfront_distribution.principal.viewer_certificate[0].ssl_support_method == "sni-only"
    error_message = "Con dominio propio: alias, certificado de ACM y TLS mínimo."
  }

  assert {
    condition     = anytrue([for o in aws_cloudfront_distribution.principal.origin : try(o.custom_origin_config[0].origin_protocol_policy == "https-only" && o.domain_name == "origen.dev.ejemplo.test", false)])
    error_message = "CloudFront habla con el ALB por HTTPS y por el nombre de su certificado."
  }

  assert {
    condition     = aws_cloudfront_distribution.principal.web_acl_id == var.arn_waf
    error_message = "El WAF se asocia a la distribución."
  }

  assert {
    condition     = one(aws_s3_bucket_cors_configuration.evidencias.cors_rule).allowed_origins == toset(["https://dev.ejemplo.test"]) && output.dominio_publico == "dev.ejemplo.test"
    error_message = "El bucket de evidencias acepta subidas desde el dominio propio."
  }
}

run "rechaza_un_dominio_sin_certificado" {
  command = plan

  variables {
    dominio = "dev.ejemplo.test"
  }

  expect_failures = [var.dominio]
}

run "la_web_y_cloudfront_registran_sus_accesos" {
  command = plan

  assert {
    condition     = aws_s3_bucket_logging.web.target_bucket == "hcm-logs-datos-123456789012" && aws_s3_bucket_logging.web.target_prefix == "web/"
    error_message = "El bucket de la web debe registrar sus accesos en el bucket de logs, bajo el prefijo web/."
  }

  assert {
    condition     = one(aws_cloudfront_distribution.principal.logging_config).bucket == "hcm-logs-borde-123456789012.s3.amazonaws.com" && !one(aws_cloudfront_distribution.principal.logging_config).include_cookies
    error_message = "CloudFront debe registrar sus solicitudes en el bucket de logs del borde, sin cookies."
  }
}
