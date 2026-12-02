# Con autenticacion = "cognito" la API pone a cada usuario en el grupo de su rol.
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

run "sin_cognito_la_api_no_tiene_permisos_sobre_usuarios" {
  command = apply

  assert {
    condition     = !strcontains(aws_iam_role_policy.tarea.policy, "cognito-idp:")
    error_message = "Con la sesión local no se concede nada de Cognito."
  }
}

run "con_cognito_la_api_solo_puede_asignar_grupos_en_su_pool" {
  command = apply

  variables {
    arns_grupos_usuarios = ["arn:aws:cognito-idp:us-east-2:123456789012:userpool/us-east-2_prueba"]
  }

  assert {
    condition     = [for s in jsondecode(aws_iam_role_policy.tarea.policy).Statement : s if try(s.Sid, "") == "AsignarGrupoDeCognito"] == [{ Sid = "AsignarGrupoDeCognito", Effect = "Allow", Action = "cognito-idp:AdminAddUserToGroup", Resource = ["arn:aws:cognito-idp:us-east-2:123456789012:userpool/us-east-2_prueba"] }]
    error_message = "Una sola acción de Cognito, acotada al user pool del entorno."
  }
}
