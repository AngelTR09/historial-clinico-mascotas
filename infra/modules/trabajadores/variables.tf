variable "nombre_proyecto" {
  type        = string
  description = "Prefijo de los recursos."
  default     = "hcm"
}

variable "etiquetas_comunes" {
  type        = map(string)
  description = "Etiquetas obligatorias del proyecto (Project, Env, Owner)."
  default     = {}
}

variable "ids_subredes_privadas" {
  type        = list(string)
  description = "Subredes privadas para las Lambdas que leen RDS."
}

variable "id_sg_funciones" {
  type        = string
  description = "Grupo de seguridad de las Lambdas dentro de la VPC."
}

variable "arn_clave_datos" {
  type        = string
  description = "ARN de la clave KMS de datos (logs y variables de entorno)."
}

variable "directorio_paquetes" {
  type        = string
  description = "Carpeta con los .zip de cada función. Los construye `pnpm trabajadores:empaquetar` desde apps/api/src/lambdas/."
  default     = "../../../workers/dist"
}

variable "arns_colas" {
  type        = map(string)
  description = "ARN de las colas SQS por nombre lógico (proyeccion, normalizacion, recordatorios)."
}

variable "urls_colas" {
  type        = map(string)
  description = "URL de las colas SQS por nombre lógico."
}

variable "arn_tabla_perfil_publico" {
  type        = string
  description = "ARN de la tabla DynamoDB de la ficha pública (la escribe el proyector)."
}

variable "nombre_tabla_perfil_publico" {
  type        = string
  description = "Nombre de la tabla DynamoDB de la ficha pública."
}

variable "arn_secreto_bd" {
  type        = string
  description = "ARN del secreto de RDS con usuario y contraseña."
}

variable "direccion_rds" {
  type        = string
  description = "Host de la base de datos."
}

variable "arns_identidades_ses" {
  type        = list(string)
  description = "ARN de las identidades de SES (remitente y destinatarios de prueba) desde las que el notificador puede enviar."

  validation {
    condition     = length(var.arns_identidades_ses) > 0
    error_message = "El notificador necesita al menos una identidad de SES: sin remitente verificado no sale ningún correo."
  }
}

variable "correo_remitente" {
  type        = string
  description = "Correo remitente de los recordatorios (identidad verificada en SES)."
}

variable "cron_recordatorios" {
  type        = string
  description = "Cuándo corre el barrido diario de recordatorios (UTC). 13:00 UTC = 08:00 en Lima."
  default     = "cron(0 13 * * ? *)"
}

variable "dias_logs" {
  type        = number
  description = "Días de retención de los logs."
  default     = 365
}

variable "variables_entorno" {
  type        = map(string)
  description = "Variables de entorno NO secretas comunes a todas las funciones."
  default     = {}
}

variable "correo_por_cola" {
  type        = bool
  description = "El notificador consume además la cola `correo`, que la API llena cuando CORREO_CANAL=cola."
  default     = false
}

variable "carga_masiva_habilitada" {
  type        = bool
  description = "Crea la Lambda carga-masiva (segundo incremento)."
  default     = false

  validation {
    condition     = !var.carga_masiva_habilitada || var.arn_secreto_pepper != ""
    error_message = "La carga masiva audita cada mascota: necesita arn_secreto_pepper."
  }
}

variable "arn_secreto_pepper" {
  type        = string
  description = "ARN del secreto doc-hmac-pepper, con el que se guarda la IP de la auditoría."
  default     = ""
}

variable "ocr_habilitado" {
  type        = bool
  description = "Crea la Lambda ocr con Textract (segundo incremento). Textract cobra por página."
  default     = false

  validation {
    condition     = !var.ocr_habilitado || (var.arn_bucket_evidencias != "" && var.nombre_bucket_evidencias != "")
    error_message = "El OCR lee las evidencias: necesita arn_bucket_evidencias y nombre_bucket_evidencias."
  }
}

variable "arn_bucket_evidencias" {
  type        = string
  description = "ARN del bucket de evidencias que lee el OCR."
  default     = ""
}

variable "nombre_bucket_evidencias" {
  type        = string
  description = "Nombre del bucket de evidencias que lee el OCR."
  default     = ""
}

variable "trazado_xray" {
  type        = bool
  description = "Trazado activo de X-Ray en las Lambdas."
  default     = false
}

variable "runtime_node" {
  type        = string
  description = "Runtime de las Lambdas. Node 20 dejó de recibir parches el 30 de abril de 2026 y AWS programa bloquear la creación de funciones con runtimes retirados: los entornos que se crean de cero deben usar una versión vigente."
  default     = "nodejs22.x"

  validation {
    condition     = can(regex("^nodejs(22|24)\\.x$", var.runtime_node))
    error_message = "El runtime debe ser nodejs22.x o nodejs24.x: los anteriores ya no tienen soporte."
  }
}

variable "nombre_limite_permisos" {
  type        = string
  description = "Política que acota los roles de este módulo (la crea el bootstrap con usar_limite_permisos). Vacío: los roles no llevan límite."
  default     = ""
}
