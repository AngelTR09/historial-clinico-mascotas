mock_provider "aws" {}

run "dos_zonas_sin_nat_y_db_cerrada" {
  command = plan

  assert {
    condition     = length(aws_subnet.publica) == 2 && length(aws_subnet.privada) == 2
    error_message = "Debe haber una subred pública y una privada por cada una de las dos zonas."
  }

  assert {
    condition     = aws_vpc_endpoint.s3.vpc_endpoint_type == "Gateway" && aws_vpc_endpoint.dynamodb.vpc_endpoint_type == "Gateway"
    error_message = "S3 y DynamoDB deben usar endpoints gateway (gratis), no NAT."
  }

  assert {
    condition     = aws_subnet.publica[0].map_public_ip_on_launch == false
    error_message = "Las subredes no asignan IP pública por defecto; lo decide cada servicio."
  }
}

run "endpoints_de_interfaz_con_dns_privado_y_alcanzables_desde_las_lambdas" {
  command = plan

  assert {
    condition     = contains(keys(aws_vpc_endpoint.interfaz), "sqs") && contains(keys(aws_vpc_endpoint.interfaz), "secretsmanager")
    error_message = "Las Lambdas en la VPC necesitan SQS (encolar recordatorios) y Secrets Manager (contraseña de RDS)."
  }

  assert {
    condition     = alltrue([for e in aws_vpc_endpoint.interfaz : e.private_dns_enabled])
    error_message = "Sin DNS privado la Lambda resuelve la dirección pública y no llega al endpoint."
  }

  assert {
    condition     = aws_vpc_security_group_ingress_rule.endpoints_desde_funciones.from_port == 443 && aws_vpc_security_group_egress_rule.funciones_hacia_endpoints.to_port == 443
    error_message = "El endpoint debe aceptar 443 desde las Lambdas y estas deben poder salir por 443 hacia él."
  }
}

run "rechaza_una_sola_zona" {
  command = plan

  variables {
    zonas = ["us-east-1a"]
  }

  expect_failures = [var.zonas]
}

run "las_zonas_por_defecto_siguen_a_la_region" {
  command = plan

  override_data {
    target = data.aws_region.actual
    values = {
      name = "us-east-2"
    }
  }

  assert {
    condition     = [for s in aws_subnet.publica : s.availability_zone] == ["us-east-2a", "us-east-2b"]
    error_message = "Sin zonas explícitas se usan <región>a y <región>b: nunca zonas de otra región."
  }
}

run "la_api_y_las_lambdas_pueden_usar_los_endpoints_de_interfaz" {
  command = plan

  assert {
    condition     = aws_vpc_endpoint.interfaz["secretsmanager"].private_dns_enabled == true
    error_message = "Con DNS privado los nombres de AWS resuelven a los endpoints para toda la VPC."
  }

  assert {
    condition     = aws_vpc_security_group_ingress_rule.endpoints_desde_api.from_port == 443 && aws_vpc_security_group_ingress_rule.endpoints_desde_api.ip_protocol == "tcp" && aws_vpc_security_group_ingress_rule.endpoints_desde_funciones.from_port == 443
    error_message = "Tanto la API como las Lambdas deben poder llegar a los endpoints por HTTPS: sin la regla de la API, la tarea no puede leer sus secretos."
  }
}

run "con_la_api_publica_no_se_crean_endpoints_de_mas" {
  command = plan

  assert {
    condition     = toset(keys(aws_vpc_endpoint.interfaz)) == toset(["secretsmanager", "sqs"]) && length(aws_vpc_security_group_egress_rule.api_https) == 1 && length(aws_vpc_security_group_egress_rule.api_hacia_endpoints) == 0
    error_message = "Por defecto no cambia el costo: dos endpoints y la salida HTTPS de la API."
  }
}

run "la_api_privada_tiene_sus_endpoints_y_no_sale_a_internet" {
  command = plan

  variables {
    api_privada     = true
    correo_por_cola = true
  }

  assert {
    condition     = toset(keys(aws_vpc_endpoint.interfaz)) == toset(["ecr.api", "ecr.dkr", "logs", "secretsmanager", "sqs"])
    error_message = "Una tarea privada necesita ecr.api, ecr.dkr y logs además de Secrets Manager y SQS."
  }

  assert {
    condition     = length(aws_vpc_security_group_egress_rule.api_https) == 0
    error_message = "La API privada no tiene salida a 0.0.0.0/0."
  }

  assert {
    condition     = length(aws_vpc_security_group_egress_rule.api_hacia_endpoints) == 1 && length(aws_vpc_security_group_egress_rule.api_hacia_s3) == 1 && length(aws_vpc_security_group_egress_rule.api_hacia_dynamodb) == 1 && aws_vpc_security_group_egress_rule.api_hacia_db.to_port == 5432
    error_message = "La API privada sale solo hacia endpoints, S3, DynamoDB y RDS."
  }
}

run "la_api_privada_puede_usar_un_endpoint_de_correo_ya_comprobado" {
  command = plan

  variables {
    api_privada              = true
    servicio_endpoint_correo = "servicio-comprobado"
  }

  assert {
    condition     = contains(keys(aws_vpc_endpoint.interfaz), "servicio-comprobado")
    error_message = "El endpoint indicado se crea con los demás."
  }
}

run "rechaza_una_api_privada_sin_camino_para_el_correo" {
  command = plan

  variables {
    api_privada = true
  }

  expect_failures = [var.api_privada]
}

run "rechaza_el_endpoint_de_smtp" {
  command = plan

  variables {
    api_privada              = true
    servicio_endpoint_correo = "email-smtp"
  }

  expect_failures = [var.servicio_endpoint_correo]
}

run "el_alb_abre_el_443_cuando_tiene_certificado" {
  command = plan

  variables {
    alb_https = true
  }

  assert {
    condition     = aws_security_group_rule.alb_desde_cloudfront.from_port == 443 && aws_security_group_rule.alb_desde_cloudfront.to_port == 443
    error_message = "Con certificado, CloudFront entra por 443 y no por 80."
  }
}

run "el_endpoint_de_cognito_solo_con_la_api_privada_y_pedido" {
  command = plan

  variables {
    api_privada      = true
    correo_por_cola  = true
    endpoint_cognito = true
  }

  assert {
    condition     = contains(keys(aws_vpc_endpoint.interfaz), "cognito-idp")
    error_message = "Con endpoint_cognito la API privada tiene el endpoint cognito-idp."
  }
}

run "sin_api_privada_no_hay_endpoint_de_cognito" {
  command = plan

  variables {
    endpoint_cognito = true
  }

  assert {
    condition     = !contains(keys(aws_vpc_endpoint.interfaz), "cognito-idp")
    error_message = "Una API con IP pública llega a Cognito por internet: no se paga el endpoint."
  }
}

run "el_endpoint_de_textract_solo_con_ocr" {
  command = plan

  variables {
    endpoint_textract = true
  }

  assert {
    condition     = toset(keys(aws_vpc_endpoint.interfaz)) == toset(["secretsmanager", "sqs", "textract"])
    error_message = "Con OCR la VPC necesita además el endpoint de Textract."
  }
}

run "trazado_privado_agrega_el_endpoint_de_xray" {
  command = plan

  variables {
    api_privada     = true
    correo_por_cola = true
    endpoint_xray   = true
  }

  assert {
    condition     = contains(keys(aws_vpc_endpoint.interfaz), "xray")
    error_message = "Sin NAT, la tarea privada llega a X-Ray por su endpoint."
  }
}

run "con_la_api_publica_no_se_paga_el_endpoint_de_xray" {
  command = plan

  variables {
    endpoint_xray = true
  }

  assert {
    condition     = !contains(keys(aws_vpc_endpoint.interfaz), "xray")
    error_message = "Las tareas públicas llegan por internet: no se crea un endpoint que cobra por hora."
  }
}

run "parametros_privados_agregan_el_endpoint_de_ssm" {
  command = plan

  variables {
    api_privada         = true
    correo_por_cola     = true
    endpoint_parametros = true
  }

  assert {
    condition     = contains(keys(aws_vpc_endpoint.interfaz), "ssm")
    error_message = "Sin NAT, la tarea privada lee sus parámetros por el endpoint de Systems Manager."
  }
}
