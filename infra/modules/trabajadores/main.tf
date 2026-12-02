# Workers asíncronos (stack del proyecto): Lambdas Node 22. Siempre existen cuatro:
#   proyector     SQS proyeccion     Postgres -> DynamoDB (ficha pública); también recarga las existentes
#   normalizador  SQS normalizacion  texto libre de vacunas -> catálogo canónico; pide reproyectar la ficha
#   recordatorios EventBridge diario busca vencimientos, ENCOLA los que aún no se despacharon y los anota;
#                                    también reencola las vacunas que el normalizador nunca atendió
#   notificador   SQS recordatorios  envía el correo por SES; si falla 3 veces va a la DLQ
# Separar "encolar" de "notificar" es lo que garantiza que ningún recordatorio se pierda
# cuando el correo falla (RNF 15 y 18).
# Del segundo incremento, solo en los entornos que las habilitan:
#   ocr           SQS ocr           Textract lee la evidencia en S3 -> Postgres (ocr_habilitado)
#   carga-masiva  SQS carga-masiva  crea el lote de mascotas de un albergue -> Postgres (carga_masiva_habilitada)

locals {
  funciones = {
    proyector = {
      cola    = "proyeccion"
      en_vpc  = true
      timeout = 60
      memoria = 256
      extra = [
        { Effect = "Allow", Action = ["dynamodb:PutItem", "dynamodb:UpdateItem", "dynamodb:DeleteItem"], Resource = var.arn_tabla_perfil_publico },
        { Effect = "Allow", Action = "secretsmanager:GetSecretValue", Resource = var.arn_secreto_bd },
        # Para la recarga manual de la proyección (`{"accion":"reconstruir-todo"}`): reencola cada mascota.
        { Effect = "Allow", Action = "sqs:SendMessage", Resource = var.arns_colas["proyeccion"] },
      ]
      entorno = { TABLA_PERFIL_PUBLICO = var.nombre_tabla_perfil_publico, URL_COLA_PROYECCION = var.urls_colas["proyeccion"] }
    }
    normalizador = {
      cola    = "normalizacion"
      en_vpc  = true
      timeout = 60
      memoria = 256
      extra = [
        { Effect = "Allow", Action = "secretsmanager:GetSecretValue", Resource = var.arn_secreto_bd },
        { Effect = "Allow", Action = "sqs:SendMessage", Resource = var.arns_colas["proyeccion"] },
      ]
      entorno = { URL_COLA_PROYECCION = var.urls_colas["proyeccion"] }
    }
    recordatorios = {
      cola    = null
      en_vpc  = true
      timeout = 120
      memoria = 256
      extra = [
        { Effect = "Allow", Action = "secretsmanager:GetSecretValue", Resource = var.arn_secreto_bd },
        # Encola recordatorios y, si un mensaje de normalización se perdió, vuelve a encolar esa vacuna.
        { Effect = "Allow", Action = "sqs:SendMessage", Resource = [var.arns_colas["recordatorios"], var.arns_colas["normalizacion"]] },
      ]
      entorno = { URL_COLA_RECORDATORIOS = var.urls_colas["recordatorios"], URL_COLA_NORMALIZACION = var.urls_colas["normalizacion"] }
    }
    notificador = {
      cola    = "recordatorios"
      en_vpc  = false
      timeout = 30
      memoria = 128
      extra = concat(
        [{ Effect = "Allow", Action = "ses:SendEmail", Resource = var.arns_identidades_ses }],
        # Con el correo por cola, además consume la cola `correo` que llena la API.
        [for sentencia in [{
          Effect   = "Allow"
          Action   = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes"]
          Resource = lookup(var.arns_colas, "correo", "")
        }] : sentencia if var.correo_por_cola || var.carga_masiva_habilitada],
      )
      entorno = { CORREO_REMITENTE = var.correo_remitente }
    }
  }

}

locals {
  # Funciones del segundo incremento: solo existen en los entornos que las habilitan.
  opcionales = {
    ocr = {
      cola         = "ocr"
      en_vpc       = true
      timeout      = 60
      memoria      = 256
      lote         = 1 # una evidencia por invocación: Textract tarda segundos y se cobra por página
      concurrencia = 2 # Textract limita las llamadas por segundo
      extra = [
        { Effect = "Allow", Action = "secretsmanager:GetSecretValue", Resource = var.arn_secreto_bd },
        # DetectDocumentText no admite permisos por recurso.
        { Effect = "Allow", Action = "textract:DetectDocumentText", Resource = "*" },
        # Textract lee el archivo con los permisos de la función; la clave de datos ya está permitida a todas.
        { Effect = "Allow", Action = "s3:GetObject", Resource = "${var.arn_bucket_evidencias}/*" },
      ]
      entorno = { OCR_ENABLED = "true", BUCKET_EVIDENCIAS = var.nombre_bucket_evidencias }
    }
    "carga-masiva" = {
      cola         = "carga-masiva"
      en_vpc       = true
      timeout      = 120 # un lote de 100 debe terminar en menos de 60 s; la visibilidad de la cola es 720
      memoria      = 256
      lote         = 1 # cada mensaje ya es un lote de hasta 100 mascotas
      concurrencia = 2
      extra = [
        { Effect = "Allow", Action = "secretsmanager:GetSecretValue", Resource = [var.arn_secreto_bd, var.arn_secreto_pepper] },
        # Pide la ficha de cada mascota creada y encola el correo de resultado para el notificador.
        { Effect = "Allow", Action = "sqs:SendMessage", Resource = [var.arns_colas["proyeccion"], lookup(var.arns_colas, "correo", "")] },
      ]
      entorno = {
        URL_COLA_PROYECCION = var.urls_colas["proyeccion"]
        URL_COLA_CORREO     = lookup(var.urls_colas, "correo", "")
        ARN_SECRETO_PEPPER  = var.arn_secreto_pepper
      }
    }
  }
  habilitadas = { ocr = var.ocr_habilitado, "carga-masiva" = var.carga_masiva_habilitada }
  todas       = merge(local.funciones, { for k, f in local.opcionales : k => f if local.habilitadas[k] })

  # La cola de correo la llenan la API (CORREO_CANAL=cola) o las funciones que corren en la VPC.
  consume_correo = var.correo_por_cola || var.carga_masiva_habilitada

  consumen_cola = { for k, f in local.todas : k => f if f.cola != null }
  en_vpc        = { for k, f in local.todas : k => f if f.en_vpc }
}

# Errores de invocaciones asíncronas (p. ej. el barrido diario) quedan guardados aquí.
resource "aws_sqs_queue" "fallidos_lambda" {
  name                      = "${var.nombre_proyecto}-lambda-dlq"
  message_retention_seconds = 1209600
  sqs_managed_sse_enabled   = true

  tags = var.etiquetas_comunes
}

resource "aws_cloudwatch_log_group" "funcion" {
  for_each = local.todas

  name              = "/aws/lambda/${var.nombre_proyecto}-${replace(each.key, "_", "-")}"
  retention_in_days = var.dias_logs
  kms_key_id        = var.arn_clave_datos

  tags = var.etiquetas_comunes
}

data "aws_caller_identity" "limite" {}

locals {
  # El límite de permisos lo crea el bootstrap; aquí solo se referencia por su ARN. Vacío (por defecto): sin límite.
  arn_limite_permisos = var.nombre_limite_permisos == "" ? null : "arn:aws:iam::${data.aws_caller_identity.limite.account_id}:policy/${var.nombre_limite_permisos}"
}

resource "aws_iam_role" "funcion" {
  for_each = local.todas

  name                 = "${var.nombre_proyecto}-${replace(each.key, "_", "-")}"
  permissions_boundary = local.arn_limite_permisos

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })

  tags = var.etiquetas_comunes
}

resource "aws_iam_role_policy_attachment" "basica" {
  for_each = local.todas

  role       = aws_iam_role.funcion[each.key].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy_attachment" "vpc" {
  for_each = local.en_vpc

  role       = aws_iam_role.funcion[each.key].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

resource "aws_iam_role_policy" "funcion" {
  for_each = local.todas

  name = "permisos-minimos"
  role = aws_iam_role.funcion[each.key].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        { Effect = "Allow", Action = "sqs:SendMessage", Resource = aws_sqs_queue.fallidos_lambda.arn },
        { Effect = "Allow", Action = ["kms:Decrypt", "kms:GenerateDataKey"], Resource = var.arn_clave_datos },
      ],
      # X-Ray no admite permisos por recurso.
      [for sentencia in [{ Effect = "Allow", Action = ["xray:PutTraceSegments", "xray:PutTelemetryRecords"], Resource = "*" }] : sentencia if var.trazado_xray],
      each.value.cola == null ? [] : [{
        Effect   = "Allow"
        Action   = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes"]
        Resource = var.arns_colas[each.value.cola]
      }],
      each.value.extra,
    )
  })
}

# aws-lambda-enable-tracing: el trazado se activa con trazado_xray (docs/adr/0004); apagado, cada función deja su log y sus errores y su DLQ tienen alarma.
#tfsec:ignore:aws-lambda-enable-tracing
resource "aws_lambda_function" "funcion" {
  #checkov:skip=CKV_AWS_50:El trazado se activa con trazado_xray, apagado porque el alcance del PMV deja X-Ray fuera (docs/adr/0004); cada funcion tiene log, y sus errores y su DLQ tienen alarma (RNF 15 y 18)
  #checkov:skip=CKV_AWS_115:Sin concurrencia reservada: una cuenta nueva solo tiene 10 de concurrencia y reservar impide crear la funcion; el limite real es maximum_concurrency de la fuente SQS (protege a RDS)
  #checkov:skip=CKV_AWS_117:El notificador solo habla con SES y SQS: meterlo en la VPC exigiria endpoints de interfaz mas
  #checkov:skip=CKV_AWS_272:Sin firma de codigo: el paquete lo construye y sube el pipeline de GitHub Actions
  for_each = local.todas

  function_name = "${var.nombre_proyecto}-${replace(each.key, "_", "-")}"
  role          = aws_iam_role.funcion[each.key].arn
  runtime       = var.runtime_node
  handler       = "index.handler"
  architectures = ["x86_64"]
  filename      = "${var.directorio_paquetes}/${each.key}.zip"
  timeout       = each.value.timeout
  memory_size   = each.value.memoria
  kms_key_arn   = var.arn_clave_datos

  environment {
    variables = merge(var.variables_entorno, each.value.entorno, each.value.en_vpc ? {
      DB_HOST        = var.direccion_rds
      ARN_SECRETO_BD = var.arn_secreto_bd
    } : {})
  }

  dynamic "vpc_config" {
    for_each = each.value.en_vpc ? [1] : []

    content {
      subnet_ids         = var.ids_subredes_privadas
      security_group_ids = [var.id_sg_funciones]
    }
  }

  dynamic "tracing_config" {
    for_each = var.trazado_xray ? [1] : []

    content {
      mode = "Active"
    }
  }

  dead_letter_config {
    target_arn = aws_sqs_queue.fallidos_lambda.arn
  }

  depends_on = [
    aws_cloudwatch_log_group.funcion,
    aws_iam_role_policy_attachment.basica,
    aws_iam_role_policy_attachment.vpc,
    aws_iam_role_policy.funcion,
  ]

  # El archivo ZIP se utiliza al crear la función. Después, el código se actualiza
  # desde deploy.yml mediante actualizar-lambdas.sh.
  # Se ignoran estos cambios para que Terraform no sobrescriba las versiones desplegadas.

  lifecycle {
    ignore_changes = [filename, source_code_hash]
  }

  tags = var.etiquetas_comunes
}

# maximum_concurrency acota cuántas invocaciones paralelas abre cada cola: protege a RDS
# cuando llega una carga masiva o el barrido de recordatorios.
resource "aws_lambda_event_source_mapping" "cola" {
  for_each = local.consumen_cola

  function_name                      = aws_lambda_function.funcion[each.key].arn
  event_source_arn                   = var.arns_colas[each.value.cola]
  batch_size                         = lookup(each.value, "lote", 10)
  maximum_batching_window_in_seconds = 5
  function_response_types            = ["ReportBatchItemFailures"]

  scaling_config {
    maximum_concurrency = lookup(each.value, "concurrencia", 5)
  }
}

# Correo a través de la cola (de la API con CORREO_CANAL=cola, o de las funciones en la VPC). Sin ventana de espera: es el código con el que
# la persona está intentando entrar.
resource "aws_lambda_event_source_mapping" "correo" {
  count = local.consume_correo ? 1 : 0

  function_name           = aws_lambda_function.funcion["notificador"].arn
  event_source_arn        = var.arns_colas["correo"]
  batch_size              = 5
  function_response_types = ["ReportBatchItemFailures"]

  scaling_config {
    maximum_concurrency = 2
  }

  depends_on = [aws_iam_role_policy.funcion]
}

resource "aws_cloudwatch_event_rule" "barrido_diario" {
  name                = "${var.nombre_proyecto}-barrido-recordatorios"
  description         = "Dispara el barrido diario de vencimientos de vacunas"
  schedule_expression = var.cron_recordatorios

  tags = var.etiquetas_comunes
}

resource "aws_cloudwatch_event_target" "barrido_diario" {
  rule = aws_cloudwatch_event_rule.barrido_diario.name
  arn  = aws_lambda_function.funcion["recordatorios"].arn
}

resource "aws_lambda_permission" "eventbridge" {
  statement_id  = "PermitirEventBridge"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.funcion["recordatorios"].function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.barrido_diario.arn
}
