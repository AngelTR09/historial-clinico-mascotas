# Registros de alias del entorno en la zona compartida: el dominio hacia CloudFront (IPv4 e IPv6) y
# origen.<dominio> hacia el ALB. Los alias no cobran consultas.

resource "aws_route53_record" "web" {
  for_each = toset(["A", "AAAA"])

  zone_id = var.id_zona
  name    = var.dominio
  type    = each.key

  alias {
    name                   = var.dns_distribucion
    zone_id                = var.zona_distribucion
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "origen" {
  #checkov:skip=CKV2_AWS_23:El alias apunta a un ALB de otro modulo, que Checkov no puede seguir
  zone_id = var.id_zona
  name    = var.nombre_origen
  type    = "A"

  alias {
    name                   = var.dns_alb
    zone_id                = var.zona_alb
    evaluate_target_health = true
  }
}
