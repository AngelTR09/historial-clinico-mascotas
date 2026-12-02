# WAF de la distribución de CloudFront. Un Web ACL de alcance CLOUDFRONT solo existe en us-east-1: es un
# requisito de AWS, y la única excepción a "todo en us-east-2" junto con el certificado de CloudFront
# (docs/adr/0002-waf-dominio-y-tls.md). Pocas reglas a propósito: se cobra por Web ACL, por regla y por solicitud.

locals {
  reglas_administradas = {
    comunes    = { grupo = "AWSManagedRulesCommonRuleSet", prioridad = 10, solo_contar = ["SizeRestrictions_BODY"] }
    reputacion = { grupo = "AWSManagedRulesAmazonIpReputationList", prioridad = 20, solo_contar = [] }
  }
}

resource "aws_wafv2_web_acl" "borde" {
  #checkov:skip=CKV2_AWS_31:Sin registro completo de solicitudes: cobra por volumen; quedan las metricas por regla y las muestras en CloudWatch, y el registro de accesos de CloudFront
  provider = aws.us_east_1

  name        = "${var.nombre_proyecto}-borde"
  description = "Reglas administradas y limite de tasa de la ficha publica"
  scope       = "CLOUDFRONT"

  default_action {
    allow {}
  }

  # SizeRestrictions_BODY bloquea cuerpos de más de 8 KB y la carga masiva (hasta 100 mascotas) los supera:
  # esa regla solo cuenta. El tamaño lo sigue limitando la API.
  dynamic "rule" {
    for_each = local.reglas_administradas

    content {
      name     = rule.key
      priority = rule.value.prioridad

      override_action {
        none {}
      }

      statement {
        managed_rule_group_statement {
          vendor_name = "AWS"
          name        = rule.value.grupo

          dynamic "rule_action_override" {
            for_each = rule.value.solo_contar

            content {
              name = rule_action_override.value

              action_to_use {
                count {}
              }
            }
          }
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${var.nombre_proyecto}-${rule.key}"
        sampled_requests_enabled   = true
      }
    }
  }

  # Entradas maliciosas conocidas, entre ellas Log4Shell. Va escrita aparte para que Checkov (CKV_AWS_192) la vea.
  rule {
    name     = "entradas-maliciosas"
    priority = 30

    override_action {
      none {}
    }

    statement {
      managed_rule_group_statement {
        vendor_name = "AWS"
        name        = "AWSManagedRulesKnownBadInputsRuleSet"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${var.nombre_proyecto}-entradas-maliciosas"
      sampled_requests_enabled   = true
    }
  }

  # La ficha pública es la única ruta sin sesión: un límite por IP frena que se la recorra por fuerza bruta.
  rule {
    name     = "limite-ficha-publica"
    priority = 40

    action {
      block {}
    }

    statement {
      rate_based_statement {
        aggregate_key_type = "IP"
        limit              = var.limite_ficha_publica

        scope_down_statement {
          byte_match_statement {
            search_string         = "/api/public/"
            positional_constraint = "STARTS_WITH"

            field_to_match {
              uri_path {}
            }

            text_transformation {
              priority = 0
              type     = "LOWERCASE"
            }
          }
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${var.nombre_proyecto}-limite-ficha-publica"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${var.nombre_proyecto}-borde"
    sampled_requests_enabled   = true
  }

  tags = var.etiquetas_comunes
}
