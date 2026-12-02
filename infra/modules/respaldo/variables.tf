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

variable "arn_clave_datos" {
  type        = string
  description = "ARN de la clave KMS que cifra la bóveda de respaldos."
}

variable "arns_recursos" {
  type        = list(string)
  description = "Recursos a respaldar (la instancia RDS)."
}

variable "dias_retencion" {
  type        = number
  description = "Días que se conservan los respaldos (máximo 35 con respaldo continuo)."
  default     = 35

  validation {
    condition     = var.dias_retencion >= 1 && var.dias_retencion <= 35
    error_message = "El respaldo continuo admite entre 1 y 35 días."
  }
}

variable "forzar_borrado" {
  type        = bool
  description = "Permite que terraform destroy borre la bóveda aunque tenga puntos de recuperación aunque tenga contenido. Solo true en dev (sin él el destroy falla); en prod siempre false y una política OPA lo impide."
  default     = false
}

variable "nombre_limite_permisos" {
  type        = string
  description = "Política que acota los roles de este módulo (la crea el bootstrap con usar_limite_permisos). Vacío: los roles no llevan límite."
  default     = ""
}
