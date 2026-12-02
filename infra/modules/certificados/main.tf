# Dos certificados de ACM, validados por DNS en la zona del proyecto:
#   - web:    en us-east-1, porque CloudFront solo acepta certificados de esa región;
#   - origen: en la región del proyecto, para el listener HTTPS del ALB. CloudFront le habla por
#             origen.<dominio>, un nombre propio que coincide con el certificado (el DNS del ALB no podría).

locals {
  nombre_origen = "origen.${var.dominio}"
}

resource "aws_acm_certificate" "web" {
  provider = aws.us_east_1

  domain_name       = var.dominio
  validation_method = "DNS"

  tags = var.etiquetas_comunes

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "validacion_web" {
  zone_id         = var.id_zona
  name            = one(aws_acm_certificate.web.domain_validation_options).resource_record_name
  type            = one(aws_acm_certificate.web.domain_validation_options).resource_record_type
  records         = [one(aws_acm_certificate.web.domain_validation_options).resource_record_value]
  ttl             = 60
  allow_overwrite = true
}

# Espera a que ACM vea el registro: si la zona no está delegada en el registrador, aquí se queda hasta agotar el plazo.
resource "aws_acm_certificate_validation" "web" {
  provider = aws.us_east_1

  certificate_arn         = aws_acm_certificate.web.arn
  validation_record_fqdns = [aws_route53_record.validacion_web.fqdn]
}

resource "aws_acm_certificate" "origen" {
  domain_name       = local.nombre_origen
  validation_method = "DNS"

  tags = var.etiquetas_comunes

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "validacion_origen" {
  zone_id         = var.id_zona
  name            = one(aws_acm_certificate.origen.domain_validation_options).resource_record_name
  type            = one(aws_acm_certificate.origen.domain_validation_options).resource_record_type
  records         = [one(aws_acm_certificate.origen.domain_validation_options).resource_record_value]
  ttl             = 60
  allow_overwrite = true
}

# Espera a que ACM vea el registro: si la zona no está delegada en el registrador, aquí se queda hasta agotar el plazo.
resource "aws_acm_certificate_validation" "origen" {
  certificate_arn         = aws_acm_certificate.origen.arn
  validation_record_fqdns = [aws_route53_record.validacion_origen.fqdn]
}
