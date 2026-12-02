variable "dominio" {
  type        = string
  description = "Dominio del proyecto, ya registrado por el equipo."

  validation {
    condition     = can(regex("^([a-z0-9]([a-z0-9-]*[a-z0-9])?\\.)+[a-z]{2,}$", var.dominio))
    error_message = "El dominio va en minúsculas, sin protocolo, sin barra y sin punto final."
  }
}

variable "etiquetas_comunes" {
  type        = map(string)
  description = "Etiquetas obligatorias del proyecto (Project, Env, Owner)."
  default     = {}
}
