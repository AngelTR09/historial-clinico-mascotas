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

variable "limite_ficha_publica" {
  type        = number
  description = "Solicitudes a la ficha pública (/api/public/) que admite una misma IP en 5 minutos antes de bloquearla. Una prueba de carga desde una sola máquina lo alcanza: subirlo solo para la prueba."
  default     = 2000

  validation {
    condition     = var.limite_ficha_publica >= 100
    error_message = "El límite de tasa mínimo es 100 solicitudes."
  }
}
