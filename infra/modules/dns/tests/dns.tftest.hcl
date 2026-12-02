mock_provider "aws" {}

variables {
  dominio           = "dev.ejemplo.test"
  id_zona           = "Z0123456789ABCDEFGHIJ"
  nombre_origen     = "origen.dev.ejemplo.test"
  dns_alb           = "alb-123.us-east-2.elb.amazonaws.com"
  zona_alb          = "ZALB"
  dns_distribucion  = "d111111abcdef8.cloudfront.net"
  zona_distribucion = "ZCF"
}

run "la_web_apunta_a_cloudfront_y_el_origen_al_alb" {
  command = plan

  assert {
    condition     = toset(keys(aws_route53_record.web)) == toset(["A", "AAAA"]) && alltrue([for r in aws_route53_record.web : r.name == "dev.ejemplo.test" && r.alias[0].name == "d111111abcdef8.cloudfront.net"])
    error_message = "El dominio del entorno apunta a CloudFront por IPv4 e IPv6."
  }

  assert {
    condition     = aws_route53_record.origen.name == "origen.dev.ejemplo.test" && one(aws_route53_record.origen.alias).name == "alb-123.us-east-2.elb.amazonaws.com"
    error_message = "El nombre de origen apunta al ALB."
  }
}
