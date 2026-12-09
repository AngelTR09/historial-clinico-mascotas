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

variable "proposito" {
  type        = string
  description = "Qué buckets registra; va en el nombre para que cada raíz de Terraform tenga el suyo (p. ej. `datos`, `tfstate`)."

  validation {
    condition     = can(regex("^[a-z0-9-]{2,20}$", var.proposito))
    error_message = "El propósito va en minúsculas, con dígitos o guiones (2 a 20 caracteres): forma parte del nombre del bucket."
  }
}

variable "arns_buckets_origen" {
  type        = list(string)
  description = "ARN de los buckets cuyos accesos se registran aquí. Solo ellos pueden entregar logs de acceso de S3 a este bucket."
  default     = []

  validation {
    condition     = alltrue([for arn in var.arns_buckets_origen : startswith(arn, "arn:aws:s3:::") && !strcontains(arn, "*")])
    error_message = "Cada bucket origen va con su ARN exacto (sin comodines)."
  }
}

variable "registrar_alb" {
  type        = bool
  description = "true: el bucket acepta los logs de acceso del ALB bajo el prefijo `alb/`."
  default     = false
}

variable "registrar_vpc" {
  type        = bool
  description = "true: el bucket acepta los logs de flujo de la VPC bajo el prefijo `vpc/`."
  default     = false
}

variable "registrar_cloudfront" {
  type        = bool
  description = "true: el bucket acepta el registro estándar de CloudFront. Activa las ACL del bucket, así que va en una instancia propia del módulo."
  default     = false
}

variable "dias_retencion" {
  type        = number
  description = "Días que se conservan los logs de acceso antes de expirar."
  default     = 90

  validation {
    condition     = var.dias_retencion >= 30
    error_message = "Conservar al menos 30 días: es la evidencia para investigar un incidente."
  }
}

variable "forzar_borrado" {
  type        = bool
  description = "true solo en dev: permite `terraform destroy` aunque el bucket tenga logs."
  default     = false
}
