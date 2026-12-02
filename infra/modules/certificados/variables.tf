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

variable "dominio" {
  type        = string
  description = "Nombre completo con el que se publica este entorno (por ejemplo dev.<zona>). Debe pertenecer a la zona indicada."

  validation {
    condition     = can(regex("^([a-z0-9]([a-z0-9-]*[a-z0-9])?\\.)+[a-z]{2,}$", var.dominio))
    error_message = "El dominio va en minúsculas, sin protocolo, sin barra y sin punto final."
  }
}

variable "id_zona" {
  type        = string
  description = "ID de la zona pública de Route 53 (la crea el bootstrap y la comparten los entornos)."

  validation {
    condition     = can(regex("^Z[A-Z0-9]+$", var.id_zona))
    error_message = "id_zona es el identificador de la zona de Route 53 (empieza con Z)."
  }
}
