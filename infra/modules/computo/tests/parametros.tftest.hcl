# Configuración que la tarea lee de Parameter Store (parametros_entorno). Vacío por defecto.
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

run "sin_parametros_no_hay_permisos_de_parameter_store" {
  command = apply

  assert {
    condition     = !strcontains(aws_iam_role_policy.ejecucion_secretos.policy, "ssm:")
    error_message = "Sin parámetros no se concede nada de Systems Manager."
  }
}

run "los_parametros_llegan_a_la_tarea_y_solo_se_leen_esos" {
  command = apply

  variables {
    parametros_entorno = { OCR_ENABLED = "arn:aws:ssm:us-east-2:123456789012:parameter/hcm/OCR_ENABLED" }
  }

  assert {
    condition     = contains(jsondecode(aws_ecs_task_definition.api.container_definitions)[0].secrets, { name = "OCR_ENABLED", valueFrom = "arn:aws:ssm:us-east-2:123456789012:parameter/hcm/OCR_ENABLED" })
    error_message = "La tarea debe recibir el parámetro como variable de entorno."
  }

  assert {
    condition     = [for s in jsondecode(aws_iam_role_policy.ejecucion_secretos.policy).Statement : s.Resource if s.Action == "ssm:GetParameters"][0] == ["arn:aws:ssm:us-east-2:123456789012:parameter/hcm/OCR_ENABLED"]
    error_message = "El rol de ejecución solo lee los parámetros que entrega."
  }
}

run "una_variable_no_puede_llegar_por_dos_caminos" {
  command = plan

  variables {
    variables_entorno  = { OCR_ENABLED = "false" }
    parametros_entorno = { OCR_ENABLED = "arn:aws:ssm:us-east-2:123456789012:parameter/hcm/OCR_ENABLED" }
  }

  expect_failures = [var.parametros_entorno]
}
