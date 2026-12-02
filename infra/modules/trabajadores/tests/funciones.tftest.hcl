mock_provider "aws" {
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/rol" }
  }

  mock_resource "aws_sqs_queue" {
    defaults = { arn = "arn:aws:sqs:us-east-1:123456789012:cola" }
  }

  mock_resource "aws_lambda_function" {
    defaults = { arn = "arn:aws:lambda:us-east-1:123456789012:function:f" }
  }

  mock_resource "aws_cloudwatch_event_rule" {
    defaults = { arn = "arn:aws:events:us-east-1:123456789012:rule/r" }
  }
}

variables {
  ids_subredes_privadas       = ["subnet-aaa", "subnet-bbb"]
  id_sg_funciones             = "sg-fun"
  arn_clave_datos             = "arn:aws:kms:us-east-1:123456789012:key/11111111-2222-3333-4444-555555555555"
  arn_tabla_perfil_publico    = "arn:aws:dynamodb:us-east-1:123456789012:table/hcm-public-profile"
  nombre_tabla_perfil_publico = "hcm-public-profile"
  arn_secreto_bd              = "arn:aws:secretsmanager:us-east-1:123456789012:secret:rds-abc123"
  direccion_rds               = "hcm.abc.us-east-1.rds.amazonaws.com"
  arns_identidades_ses        = ["arn:aws:ses:us-east-1:123456789012:identity/no-responder@hcm.example"]
  correo_remitente            = "no-responder@hcm.example"
  arns_colas = {
    proyeccion    = "arn:aws:sqs:us-east-1:123456789012:hcm-proyeccion"
    normalizacion = "arn:aws:sqs:us-east-1:123456789012:hcm-normalizacion"
    recordatorios = "arn:aws:sqs:us-east-1:123456789012:hcm-recordatorios"
  }
  urls_colas = {
    proyeccion    = "https://sqs.us-east-1.amazonaws.com/123456789012/hcm-proyeccion"
    normalizacion = "https://sqs.us-east-1.amazonaws.com/123456789012/hcm-normalizacion"
    recordatorios = "https://sqs.us-east-1.amazonaws.com/123456789012/hcm-recordatorios"
  }
}

run "cuatro_funciones_con_concurrencia_acotada_y_barrido_diario" {
  command = plan

  assert {
    condition     = length(aws_lambda_function.funcion) == 4
    error_message = "Deben existir proyector, normalizador, recordatorios y notificador."
  }

  assert {
    condition     = alltrue([for k, m in aws_lambda_event_source_mapping.cola : m.scaling_config[0].maximum_concurrency <= 5])
    error_message = "Cada cola acota su concurrencia para proteger a RDS."
  }

  assert {
    condition     = length(aws_lambda_event_source_mapping.cola) == 3 && aws_cloudwatch_event_rule.barrido_diario.schedule_expression == "cron(0 13 * * ? *)"
    error_message = "Tres funciones consumen colas y los recordatorios salen del barrido diario de las 08:00 de Lima."
  }

  assert {
    condition     = aws_lambda_function.funcion["notificador"].runtime == "nodejs22.x" && length(aws_lambda_function.funcion["notificador"].vpc_config) == 0
    error_message = "Node 22 y el notificador fuera de la VPC (solo habla con SES y SQS)."
  }
}

run "el_notificador_envia_por_ses_y_el_normalizador_puede_pedir_la_proyeccion" {
  # apply con proveedor simulado: el JSON de la política y el entorno se conocen solo tras aplicar.
  command = apply

  assert {
    condition     = aws_lambda_function.funcion["notificador"].environment[0].variables["CORREO_REMITENTE"] == "no-responder@hcm.example"
    error_message = "El notificador necesita el remitente verificado en SES."
  }

  assert {
    condition     = strcontains(aws_iam_role_policy.funcion["notificador"].policy, "ses:SendEmail") && !strcontains(aws_iam_role_policy.funcion["notificador"].policy, "sns:Publish")
    error_message = "El notificador envía por SES y ya no necesita publicar en SNS."
  }

  assert {
    condition     = aws_lambda_function.funcion["normalizador"].environment[0].variables["URL_COLA_PROYECCION"] == var.urls_colas["proyeccion"] && strcontains(aws_iam_role_policy.funcion["normalizador"].policy, var.arns_colas["proyeccion"])
    error_message = "El normalizador pide reproyectar la ficha pública: necesita la URL y permiso para enviar a la cola de proyección."
  }

  assert {
    condition     = aws_lambda_function.funcion["proyector"].environment[0].variables["URL_COLA_PROYECCION"] == var.urls_colas["proyeccion"] && strcontains(aws_iam_role_policy.funcion["proyector"].policy, "sqs:SendMessage")
    error_message = "El proyector reencola las mascotas existentes en la recarga manual: necesita la URL y el permiso."
  }

  assert {
    condition     = aws_lambda_function.funcion["recordatorios"].environment[0].variables["URL_COLA_NORMALIZACION"] == var.urls_colas["normalizacion"] && strcontains(aws_iam_role_policy.funcion["recordatorios"].policy, var.arns_colas["normalizacion"]) && strcontains(aws_iam_role_policy.funcion["recordatorios"].policy, var.arns_colas["recordatorios"])
    error_message = "El barrido diario encola recordatorios y reencola las vacunas sin normalizar: necesita las dos URL y permiso sobre las dos colas."
  }
}

run "sin_correo_por_cola_el_notificador_no_toca_la_cola_de_correo" {
  command = plan

  assert {
    condition     = length(aws_lambda_event_source_mapping.correo) == 0
    error_message = "Por defecto la API envía por SES: nadie consume la cola de correo."
  }
}

run "con_correo_por_cola_el_notificador_la_consume_sin_esperar" {
  command = apply

  variables {
    correo_por_cola = true
    arns_colas = {
      proyeccion    = "arn:aws:sqs:us-east-1:123456789012:hcm-proyeccion"
      normalizacion = "arn:aws:sqs:us-east-1:123456789012:hcm-normalizacion"
      recordatorios = "arn:aws:sqs:us-east-1:123456789012:hcm-recordatorios"
      correo        = "arn:aws:sqs:us-east-1:123456789012:hcm-correo"
    }
  }

  assert {
    condition     = length(aws_lambda_event_source_mapping.correo) == 1 && aws_lambda_event_source_mapping.correo[0].event_source_arn == var.arns_colas["correo"] && coalesce(aws_lambda_event_source_mapping.correo[0].maximum_batching_window_in_seconds, 0) == 0
    error_message = "El notificador consume la cola de correo sin ventana de espera."
  }

  assert {
    condition     = strcontains(aws_iam_role_policy.funcion["notificador"].policy, var.arns_colas["correo"]) && strcontains(aws_iam_role_policy.funcion["notificador"].policy, "sqs:ReceiveMessage")
    error_message = "El notificador necesita permiso para consumir la cola de correo."
  }
}

run "sin_habilitarla_no_existe_la_carga_masiva" {
  command = plan

  assert {
    condition     = !contains(keys(aws_lambda_function.funcion), "carga-masiva")
    error_message = "La carga masiva es del segundo incremento: apagada por defecto."
  }
}

run "con_carga_masiva_hay_funcion_en_la_vpc_y_el_correo_sale_por_cola" {
  command = apply

  variables {
    carga_masiva_habilitada = true
    arn_secreto_pepper      = "arn:aws:secretsmanager:us-east-1:123456789012:secret:hcm/doc-hmac-pepper-abc123"
    arns_colas = {
      proyeccion     = "arn:aws:sqs:us-east-1:123456789012:hcm-proyeccion"
      normalizacion  = "arn:aws:sqs:us-east-1:123456789012:hcm-normalizacion"
      recordatorios  = "arn:aws:sqs:us-east-1:123456789012:hcm-recordatorios"
      correo         = "arn:aws:sqs:us-east-1:123456789012:hcm-correo"
      "carga-masiva" = "arn:aws:sqs:us-east-1:123456789012:hcm-carga-masiva"
    }
    urls_colas = {
      proyeccion    = "https://sqs.us-east-1.amazonaws.com/123456789012/hcm-proyeccion"
      normalizacion = "https://sqs.us-east-1.amazonaws.com/123456789012/hcm-normalizacion"
      recordatorios = "https://sqs.us-east-1.amazonaws.com/123456789012/hcm-recordatorios"
      correo        = "https://sqs.us-east-1.amazonaws.com/123456789012/hcm-correo"
    }
  }

  assert {
    condition     = length(aws_lambda_function.funcion["carga-masiva"].vpc_config) == 1 && aws_lambda_function.funcion["carga-masiva"].timeout == 120
    error_message = "La carga masiva corre en la VPC con tiempo para el lote."
  }

  assert {
    condition     = aws_lambda_event_source_mapping.cola["carga-masiva"].batch_size == 1 && aws_lambda_event_source_mapping.cola["carga-masiva"].scaling_config[0].maximum_concurrency == 2
    error_message = "Un lote por invocación y concurrencia acotada para proteger a RDS."
  }

  assert {
    condition     = length(aws_lambda_event_source_mapping.correo) == 1
    error_message = "El correo de la carga masiva sale por la cola: el notificador debe consumirla."
  }

  assert {
    condition     = strcontains(aws_iam_role_policy.funcion["carga-masiva"].policy, var.arn_secreto_pepper) && !strcontains(aws_iam_role_policy.funcion["carga-masiva"].policy, "ses:") && !strcontains(aws_iam_role_policy.funcion["carga-masiva"].policy, "dynamodb:")
    error_message = "Mínimo privilegio: lee sus dos secretos y encola; no envía correo ni toca DynamoDB."
  }
}

run "sin_habilitarlo_no_existe_el_ocr" {
  command = plan

  assert {
    condition     = !contains(keys(aws_lambda_function.funcion), "ocr")
    error_message = "OCR apagado por defecto (política de costos)."
  }
}

run "con_ocr_la_funcion_va_en_la_vpc_con_permisos_minimos" {
  command = apply

  variables {
    ocr_habilitado           = true
    arn_bucket_evidencias    = "arn:aws:s3:::hcm-evidencias-123456789012"
    nombre_bucket_evidencias = "hcm-evidencias-123456789012"
    arns_colas = {
      proyeccion    = "arn:aws:sqs:us-east-1:123456789012:hcm-proyeccion"
      normalizacion = "arn:aws:sqs:us-east-1:123456789012:hcm-normalizacion"
      recordatorios = "arn:aws:sqs:us-east-1:123456789012:hcm-recordatorios"
      ocr           = "arn:aws:sqs:us-east-1:123456789012:hcm-ocr"
    }
  }

  assert {
    condition     = length(aws_lambda_function.funcion["ocr"].vpc_config) == 1 && aws_lambda_function.funcion["ocr"].environment[0].variables["OCR_ENABLED"] == "true" && aws_lambda_function.funcion["ocr"].environment[0].variables["BUCKET_EVIDENCIAS"] == "hcm-evidencias-123456789012"
    error_message = "El OCR corre en la VPC y sabe de qué bucket lee."
  }

  assert {
    condition     = aws_lambda_event_source_mapping.cola["ocr"].event_source_arn == var.arns_colas["ocr"] && aws_lambda_event_source_mapping.cola["ocr"].scaling_config[0].maximum_concurrency == 2
    error_message = "Consume la cola ocr con concurrencia acotada."
  }

  assert {
    condition     = strcontains(aws_iam_role_policy.funcion["ocr"].policy, "textract:DetectDocumentText") && strcontains(aws_iam_role_policy.funcion["ocr"].policy, "arn:aws:s3:::hcm-evidencias-123456789012/*") && !strcontains(aws_iam_role_policy.funcion["ocr"].policy, "s3:PutObject") && !strcontains(aws_iam_role_policy.funcion["ocr"].policy, "dynamodb:")
    error_message = "El OCR solo detecta texto y lee las evidencias."
  }

  assert {
    condition     = length(aws_lambda_event_source_mapping.correo) == 0
    error_message = "El OCR no envía correo."
  }
}

run "rechaza_ocr_sin_bucket" {
  command = plan

  variables {
    ocr_habilitado = true
  }

  expect_failures = [var.ocr_habilitado]
}

run "sin_trazado_no_hay_permisos_de_xray" {
  command = apply

  assert {
    condition     = alltrue([for f in aws_lambda_function.funcion : length(f.tracing_config) == 0 || f.tracing_config[0].mode != "Active"]) && alltrue([for p in aws_iam_role_policy.funcion : !strcontains(p.policy, "xray:")])
    error_message = "X-Ray apagado por defecto."
  }
}

run "con_trazado_todas_las_funciones_trazan_y_pueden_escribir" {
  command = apply

  variables {
    trazado_xray = true
  }

  assert {
    condition     = alltrue([for f in aws_lambda_function.funcion : f.tracing_config[0].mode == "Active"]) && alltrue([for p in aws_iam_role_policy.funcion : strcontains(p.policy, "xray:PutTraceSegments")])
    error_message = "Con trazado_xray cada función traza y tiene permiso para enviar sus segmentos."
  }
}

run "un_runtime_sin_soporte_se_rechaza" {
  command = plan

  variables {
    runtime_node = "nodejs20.x"
  }

  expect_failures = [var.runtime_node]
}

run "con_limite_todas_las_funciones_lo_llevan" {
  command = plan

  override_data {
    target = data.aws_caller_identity.limite
    values = { account_id = "123456789012" }
  }

  variables {
    nombre_limite_permisos = "hcm-limite-permisos"
  }

  assert {
    condition     = length(aws_iam_role.funcion) > 0 && alltrue([for r in aws_iam_role.funcion : endswith(r.permissions_boundary, ":policy/hcm-limite-permisos")])
    error_message = "Los roles de todas las Lambdas llevan el límite."
  }
}
