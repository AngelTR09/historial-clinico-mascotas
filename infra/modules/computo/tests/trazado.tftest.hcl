# Trazado de la API en X-Ray (trazado_api). Apagado por defecto.
mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_region" {
    defaults = { name = "us-east-2" }
  }
  mock_resource "aws_ecr_repository" {
    defaults = { repository_url = "123456789012.dkr.ecr.us-east-2.amazonaws.com/hcm-api", arn = "arn:aws:ecr:us-east-2:123456789012:repository/hcm-api" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/hcm-api" }
  }
  mock_resource "aws_ecs_task_definition" {
    defaults = { arn = "arn:aws:ecs:us-east-2:123456789012:task-definition/hcm-api:1" }
  }
  mock_resource "aws_lb" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-2:123456789012:loadbalancer/app/hcm-alb/1", arn_suffix = "app/hcm-alb/1" }
  }
  mock_resource "aws_lb_target_group" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-2:123456789012:targetgroup/hcm-api/1", arn_suffix = "targetgroup/hcm-api/1" }
  }
}

variables {
  id_vpc                = "vpc-123"
  ids_subredes_publicas = ["subnet-aaa", "subnet-bbb"]
  id_sg_alb             = "sg-alb"
  id_sg_api             = "sg-api"
  id_bucket_logs        = "hcm-logs-datos-123456789012"
  arn_clave_datos       = "arn:aws:kms:us-east-2:123456789012:key/11111111-2222-3333-4444-555555555555"
  arn_bucket_evidencias = "arn:aws:s3:::hcm-evidencias-123456789012"
  arns_tablas_dynamodb  = ["arn:aws:dynamodb:us-east-2:123456789012:table/hcm-public-profile"]
  arns_colas            = ["arn:aws:sqs:us-east-2:123456789012:hcm-ocr"]
  arns_secretos         = ["arn:aws:secretsmanager:us-east-2:123456789012:secret:hcm/doc-hmac-pepper-abc123"]
}

run "sin_trazado_la_tarea_no_cambia" {
  command = apply

  assert {
    condition     = length(jsondecode(aws_ecs_task_definition.api.container_definitions)) == 1
    error_message = "Sin trazado_api la tarea solo lleva el contenedor de la API."
  }

  assert {
    condition     = !strcontains(aws_iam_role_policy.tarea.policy, "xray:")
    error_message = "Apagado, no se concede nada de X-Ray."
  }

  assert {
    condition     = !contains([for e in jsondecode(aws_ecs_task_definition.api.container_definitions)[0].environment : e.name], "TRAZADO_ENABLED")
    error_message = "Sin trazado_api no se enciende el trazado en la aplicación."
  }
}

run "trazado_agrega_el_colector_y_solo_permite_escribir_trazas" {
  command = apply

  variables {
    trazado_api     = true
    imagen_colector = "123456789012.dkr.ecr.us-east-2.amazonaws.com/aws-otel-collector:v0.0.0-prueba"
  }

  assert {
    condition     = [for c in jsondecode(aws_ecs_task_definition.api.container_definitions) : c.name] == ["api", "colector-trazas"]
    error_message = "El colector va junto a la API, que sigue siendo el primer contenedor."
  }

  assert {
    condition     = jsondecode(aws_ecs_task_definition.api.container_definitions)[1].essential == false && jsondecode(aws_ecs_task_definition.api.container_definitions)[1].readonlyRootFilesystem == true && !can(jsondecode(aws_ecs_task_definition.api.container_definitions)[1].portMappings)
    error_message = "El colector no es esencial, tiene el sistema de archivos de solo lectura y no publica puertos."
  }

  assert {
    condition     = strcontains(jsondecode(aws_ecs_task_definition.api.container_definitions)[1].environment[0].value, "127.0.0.1:4318") && strcontains(jsondecode(aws_ecs_task_definition.api.container_definitions)[1].environment[0].value, "awsxray")
    error_message = "El colector escucha solo dentro de la tarea y entrega a X-Ray."
  }

  assert {
    condition     = contains(jsondecode(aws_ecs_task_definition.api.container_definitions)[0].environment, { name = "TRAZADO_ENABLED", value = "true" })
    error_message = "La API debe arrancar con el trazado encendido."
  }

  assert {
    condition     = [for s in jsondecode(aws_iam_role_policy.tarea.policy).Statement : s.Action if try(s.Sid, "") == "EscribirTrazas"][0] == ["xray:PutTraceSegments", "xray:PutTelemetryRecords"]
    error_message = "Solo se permite escribir trazas."
  }
}

run "trazado_sin_imagen_se_rechaza" {
  command = plan

  variables {
    trazado_api = true
  }

  expect_failures = [var.imagen_colector]
}

run "trazado_con_latest_se_rechaza" {
  command = plan

  variables {
    trazado_api     = true
    imagen_colector = "public.ecr.aws/aws-observability/aws-otel-collector:latest"
  }

  expect_failures = [var.imagen_colector]
}

run "tareas_privadas_exigen_la_imagen_en_ecr_privado" {
  command = plan

  variables {
    trazado_api           = true
    tareas_privadas       = true
    ids_subredes_privadas = ["subnet-ccc", "subnet-ddd"]
    imagen_colector       = "public.ecr.aws/aws-observability/aws-otel-collector:v0.0.0-prueba"
  }

  expect_failures = [var.imagen_colector]
}
