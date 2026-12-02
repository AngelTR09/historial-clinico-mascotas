mock_provider "aws" {}

mock_provider "aws" {
  alias = "us_east_1"
}

variables {
  dominio = "dev.ejemplo.test"
  id_zona = "Z0123456789ABCDEFGHIJ"
}

run "un_certificado_para_la_web_y_otro_para_el_origen" {
  command = plan

  assert {
    condition     = aws_acm_certificate.web.domain_name == "dev.ejemplo.test" && aws_acm_certificate.origen.domain_name == "origen.dev.ejemplo.test"
    error_message = "La web usa el dominio del entorno y el ALB su nombre de origen."
  }

  assert {
    condition     = aws_acm_certificate.web.validation_method == "DNS" && aws_acm_certificate.origen.validation_method == "DNS"
    error_message = "Los certificados se validan por DNS."
  }

  assert {
    condition     = output.nombre_origen == "origen.dev.ejemplo.test"
    error_message = "El nombre de origen debe coincidir con el certificado del ALB."
  }
}

run "rechaza_un_dominio_con_protocolo" {
  command = plan

  variables {
    dominio = "https://ejemplo.test"
  }

  expect_failures = [var.dominio]
}

run "rechaza_una_zona_mal_escrita" {
  command = plan

  variables {
    id_zona = "ejemplo.test"
  }

  expect_failures = [var.id_zona]
}
