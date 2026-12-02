variable "nombre_proyecto" {
  type        = string
  description = "Prefijo de los recursos de red."
  default     = "hcm"
}

variable "etiquetas_comunes" {
  type        = map(string)
  description = "Etiquetas obligatorias del proyecto (Project, Env, Owner)."
  default     = {}
}

variable "cidr_vpc" {
  type        = string
  description = "Rango de direcciones de la VPC."
  default     = "10.0.0.0/16"
}

variable "zonas" {
  type        = list(string)
  description = "Zonas de disponibilidad. Vacío: <región>a y <región>b. El PDF exige dos (RNF 08 y 11)."
  default     = []

  validation {
    condition     = length(var.zonas) == 0 || length(var.zonas) >= 2
    error_message = "Se necesitan al menos dos zonas de disponibilidad (RNF 08 y 11)."
  }
}

variable "endpoints_interfaz" {
  type        = set(string)
  description = "Servicios con endpoint de interfaz para las Lambdas en subred privada (sin NAT no llegan a internet). secretsmanager: leer la contraseña de RDS; sqs: la Lambda de recordatorios encola. Cada uno cuesta ~USD 0,01 por hora y zona mientras exista."
  default     = ["secretsmanager", "sqs"]
}

variable "api_privada" {
  type        = bool
  description = "La API corre en las subredes privadas, sin IP pública y sin NAT: se crean los endpoints que Fargate necesita (ECR y CloudWatch Logs) y su salida queda limitada a los endpoints, S3, DynamoDB y RDS. Cada endpoint de interfaz cobra por hora y por zona (docs/adr/0001-api-en-subredes-privadas.md)."
  default     = false

  validation {
    condition     = !var.api_privada || var.correo_por_cola || var.servicio_endpoint_correo != ""
    error_message = "Sin NAT la API no llega a SES: usar el correo por cola (correo_por_cola) o indicar en servicio_endpoint_correo el endpoint de SES comprobado en la consola."
  }
}

variable "correo_por_cola" {
  type        = bool
  description = "La API encola el correo y lo envía la Lambda notificador, que está fuera de la VPC."
  default     = false
}

variable "servicio_endpoint_correo" {
  type        = string
  description = "Nombre corto del servicio del endpoint de interfaz con el que la API llega a SES (lo que sigue a com.amazonaws.<región>.). Sin confirmar: buscarlo en VPC > Endpoints > Crear endpoint antes de escribirlo. Vacío: no se crea."
  default     = ""

  validation {
    condition     = var.servicio_endpoint_correo == "" || can(regex("^[a-z0-9][a-z0-9.-]*$", var.servicio_endpoint_correo))
    error_message = "Escribir solo el nombre corto del servicio, sin com.amazonaws.<región>."
  }

  validation {
    condition     = !endswith(var.servicio_endpoint_correo, "smtp")
    error_message = "El endpoint de SMTP no sirve: la API envía con la API de SES (SDK), no por SMTP."
  }
}

variable "alb_https" {
  type        = bool
  description = "El ALB recibe a CloudFront por el puerto 443 (con certificado propio) en lugar del 80."
  default     = false
}

variable "endpoint_cognito" {
  type        = bool
  description = "Con la API privada y autenticación con Cognito, crea el endpoint de interfaz cognito-idp para descargar las claves del user pool. SIN COMPROBAR que la ruta del JWKS se sirva por él: probar en dev (docs/adr/0003-autenticacion-con-cognito.md)."
  default     = false
}

variable "endpoint_textract" {
  type        = bool
  description = "Endpoint de interfaz de Textract para la Lambda ocr, que corre en la VPC sin NAT. Cobra por hora y por zona."
  default     = false
}

variable "endpoint_xray" {
  type        = bool
  description = "Endpoint de interfaz de X-Ray para el colector de la API privada (trazado_api). Cobra por hora y por zona."
  default     = false
}

variable "endpoint_parametros" {
  type        = bool
  description = "Endpoint de interfaz de Systems Manager para que la tarea privada lea sus parámetros al arrancar. Cobra por hora y por zona."
  default     = false
}
