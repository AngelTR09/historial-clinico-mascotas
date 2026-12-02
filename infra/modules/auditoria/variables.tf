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

variable "dias_retencion" {
  type        = number
  description = "Días que se conservan los registros de CloudTrail en S3."
  default     = 365

  validation {
    condition     = var.dias_retencion >= 90
    error_message = "Menos de 90 días no agrega nada al historial de eventos que la consola ya guarda."
  }
}

variable "forzar_borrado" {
  type        = bool
  description = "Permite que terraform destroy borre el bucket aunque tenga registros. Por defecto no: son evidencia."
  default     = false
}
