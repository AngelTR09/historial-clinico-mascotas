# Colas SQS con su DLQ y el tema SNS de alertas. El PDF exige que un recordatorio no se pierda
# aunque el servicio de notificaciones falle (RNF 15 y 18): el mensaje reintenta
# `maximo_recepciones` veces y luego queda guardado en la DLQ.
#
# Las colas existen siempre (sin mensajes no cobran). Las de OCR y carga masiva solo tienen consumidor
# cuando el entorno las habilita (módulo trabajadores).

locals {
  colas = toset(["normalizacion", "proyeccion", "recordatorios", "correo", "ocr", "carga-masiva"])

  # La cola de correo lleva el destinatario y, en el inicio de sesión, un código que vence en 15 minutos: no se
  # guarda días. Su visibilidad es corta (6 veces el tiempo del notificador) para que un reintento no tarde 12 minutos.
  retencion_segundos        = { correo = 3600 }
  retencion_fallidos        = { correo = 86400 }
  visibilidad_segundos_cola = { correo = 180 }

  # Con la cuenta de SES en sandbox, el remitente y cada destinatario deben estar verificados.
  identidades_ses = toset(compact(concat([var.correo_remitente], var.correos_ses_prueba)))
}

resource "aws_sqs_queue" "fallidos" {
  for_each = local.colas

  name                      = "${var.nombre_proyecto}-${each.key}-dlq"
  message_retention_seconds = lookup(local.retencion_fallidos, each.key, 1209600)
  sqs_managed_sse_enabled   = true

  tags = var.etiquetas_comunes
}

resource "aws_sqs_queue" "cola" {
  for_each = local.colas

  name                       = "${var.nombre_proyecto}-${each.key}"
  visibility_timeout_seconds = lookup(local.visibilidad_segundos_cola, each.key, var.visibilidad_segundos)
  message_retention_seconds  = lookup(local.retencion_segundos, each.key, 345600)
  receive_wait_time_seconds  = 20
  sqs_managed_sse_enabled    = true

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.fallidos[each.key].arn
    maxReceiveCount     = var.maximo_recepciones
  })

  tags = var.etiquetas_comunes
}

resource "aws_sns_topic" "alertas" {
  name              = "${var.nombre_proyecto}-alertas"
  kms_master_key_id = var.arn_clave_datos

  tags = var.etiquetas_comunes
}

# No hay tema SNS de recordatorios: en el diagrama del PMV el recordatorio va de la cola `recordatorios`
# a la Lambda notificador y de ahí a SES. El tema que existía no tenía quien publicara ni quien escuchara.

resource "aws_sns_topic_subscription" "alertas_correo" {
  for_each = toset(var.correos_alerta)

  topic_arn = aws_sns_topic.alertas.arn
  protocol  = "email"
  endpoint  = each.value
}

# SES entrega el correo al dueño: el código de 6 dígitos del login y los recordatorios de vacunas
# (RNF 15 y 18). Cada identidad queda "pendiente" hasta que su titular abre el enlace que AWS le envía.
resource "aws_sesv2_email_identity" "correo" {
  for_each = local.identidades_ses

  email_identity = each.value

  tags = var.etiquetas_comunes
}
