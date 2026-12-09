mock_provider "aws" {}

variables {
  id_bucket_logs        = "hcm-logs-datos-123456789012"
  id_vpc                = "vpc-123"
  ids_subredes_publicas = ["subnet-aaa", "subnet-bbb"]
  id_sg_alb             = "sg-alb"
  id_sg_api             = "sg-api"
  arn_clave_datos       = "arn:aws:kms:us-east-1:123456789012:key/11111111-2222-3333-4444-555555555555"
  arn_bucket_evidencias = "arn:aws:s3:::hcm-evidencias-123456789012"
  arns_tablas_dynamodb  = ["arn:aws:dynamodb:us-east-1:123456789012:table/hcm-public-profile"]
  arns_colas            = ["arn:aws:sqs:us-east-1:123456789012:hcm-ocr"]
  arns_secretos         = ["arn:aws:secretsmanager:us-east-1:123456789012:secret:hcm/doc-hmac-pepper-abc123"]
}

run "api_con_rollback_autoescalado_y_tareas_minimas" {
  command = plan

  assert {
    condition     = aws_ecs_service.api.deployment_circuit_breaker[0].enable && aws_ecs_service.api.deployment_circuit_breaker[0].rollback
    error_message = "Una versión rota debe revertirse sola."
  }

  assert {
    condition     = aws_appautoscaling_target.api.min_capacity == 1 && aws_appautoscaling_target.api.max_capacity == 4
    error_message = "Por defecto 1 a 4 tareas."
  }

  assert {
    condition     = aws_appautoscaling_policy.cpu.target_tracking_scaling_policy_configuration[0].scale_out_cooldown == 60
    error_message = "El escalado hacia afuera debe reaccionar en menos de 90 s (SLO de escalado)."
  }

  assert {
    condition     = aws_ecr_repository.api.image_tag_mutability == "IMMUTABLE" && aws_ecr_repository.api.image_scanning_configuration[0].scan_on_push
    error_message = "Las imágenes son inmutables y se escanean al subirlas."
  }
}

run "dos_tareas_para_rnf_08_y_11" {
  command = plan

  variables {
    tareas_minimas = 2
  }

  assert {
    condition     = aws_appautoscaling_target.api.min_capacity == 2
    error_message = "Con tareas_minimas = 2 hay una tarea por zona."
  }
}

run "rechaza_cero_tareas" {
  command = plan

  variables {
    tareas_minimas = 0
  }

  expect_failures = [var.tareas_minimas]
}

run "no_fuerza_el_borrado_por_defecto" {
  command = plan

  assert {
    condition     = aws_ecr_repository.api.force_delete == false
    error_message = "Por defecto el destroy no debe borrar con contenido: solo dev lo activa."
  }
}

run "dev_puede_forzar_el_borrado" {
  command = plan

  variables {
    forzar_borrado = true
  }

  assert {
    condition     = aws_ecr_repository.api.force_delete == true
    error_message = "Con forzar_borrado el destroy debe poder borrar con contenido (dev)."
  }
}

run "por_defecto_las_tareas_siguen_en_las_subredes_publicas" {
  command = plan

  assert {
    condition     = aws_ecs_service.api.network_configuration[0].assign_public_ip && toset(aws_ecs_service.api.network_configuration[0].subnets) == toset(var.ids_subredes_publicas)
    error_message = "Sin habilitar la red privada nada cambia."
  }
}

run "las_tareas_privadas_no_tienen_ip_publica_y_el_alb_sigue_publico" {
  command = plan

  variables {
    tareas_privadas       = true
    ids_subredes_privadas = ["subnet-ccc", "subnet-ddd"]
    dependencias_red      = ["vpce-1", "vpce-2"]
  }

  assert {
    condition     = !aws_ecs_service.api.network_configuration[0].assign_public_ip && toset(aws_ecs_service.api.network_configuration[0].subnets) == toset(["subnet-ccc", "subnet-ddd"])
    error_message = "Las tareas privadas van en las subredes privadas y sin IP pública."
  }

  assert {
    condition     = toset(aws_lb.api.subnets) == toset(var.ids_subredes_publicas)
    error_message = "El ALB sigue en las subredes públicas."
  }

  assert {
    condition     = terraform_data.red_lista.input == tolist(["vpce-1", "vpce-2"])
    error_message = "El servicio depende de los recursos de red que recibe."
  }
}

run "rechaza_tareas_privadas_sin_subredes_privadas" {
  command = plan

  variables {
    tareas_privadas = true
  }

  expect_failures = [var.tareas_privadas]
}

run "sin_certificado_el_alb_escucha_en_http" {
  command = plan

  assert {
    condition     = length(aws_lb_listener.http) == 1 && length(aws_lb_listener.https) == 0
    error_message = "Sin dominio propio solo existe el listener HTTP."
  }
}

run "con_certificado_el_alb_escucha_solo_en_https" {
  command = plan

  variables {
    https           = true
    arn_certificado = "arn:aws:acm:us-east-2:123456789012:certificate/abc"
  }

  assert {
    condition     = length(aws_lb_listener.http) == 0 && aws_lb_listener.https[0].port == 443 && aws_lb_listener.https[0].protocol == "HTTPS" && aws_lb_listener.https[0].ssl_policy == "ELBSecurityPolicy-TLS13-1-2-2021-06"
    error_message = "Con certificado solo hay HTTPS en 443 con TLS 1.2 o superior."
  }
}

run "rechaza_https_sin_certificado" {
  command = plan

  variables {
    https = true
  }

  expect_failures = [var.https]
}

run "los_roles_no_llevan_limite_por_defecto" {
  command = plan

  assert {
    condition     = aws_iam_role.tarea.permissions_boundary == null && aws_iam_role.ejecucion.permissions_boundary == null
    error_message = "Sin nombre_limite_permisos los roles quedan como estaban."
  }
}

run "con_limite_los_dos_roles_lo_llevan" {
  command = plan

  override_data {
    target = data.aws_caller_identity.limite
    values = { account_id = "123456789012" }
  }

  variables {
    nombre_limite_permisos = "hcm-limite-permisos"
  }

  assert {
    condition     = endswith(aws_iam_role.tarea.permissions_boundary, ":policy/hcm-limite-permisos") && endswith(aws_iam_role.ejecucion.permissions_boundary, ":policy/hcm-limite-permisos")
    error_message = "Los roles de la tarea y de ejecución llevan el límite."
  }
}

run "el_alb_registra_sus_accesos" {
  command = plan

  assert {
    condition     = one(aws_lb.api.access_logs).enabled && one(aws_lb.api.access_logs).bucket == "hcm-logs-datos-123456789012" && one(aws_lb.api.access_logs).prefix == "alb"
    error_message = "El ALB debe entregar sus logs de acceso al bucket de logs, bajo el prefijo alb."
  }
}
