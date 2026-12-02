mock_provider "aws" {}

variables {
  dominio = "ejemplo.test"
}

run "una_zona_publica_con_el_dominio" {
  command = plan

  assert {
    condition     = aws_route53_zone.principal.name == "ejemplo.test" && length(aws_route53_zone.principal.vpc) == 0
    error_message = "La zona es pública y lleva el nombre del dominio."
  }
}

run "rechaza_un_dominio_mal_escrito" {
  command = plan

  variables {
    dominio = "Ejemplo.test."
  }

  expect_failures = [var.dominio]
}
