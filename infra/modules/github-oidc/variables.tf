variable "nombre_proyecto" {
  type        = string
  description = "Prefijo de los roles."
  default     = "hcm"
}

variable "repositorio_github" {
  type        = string
  description = "Repositorio autorizado, con formato dueño/nombre."

  validation {
    condition     = can(regex("^[A-Za-z0-9-_.]+/[A-Za-z0-9-_.]+$", var.repositorio_github))
    error_message = "Usar el formato dueño/nombre, por ejemplo AngelTR09/historial-clinico-mascotas."
  }
}

variable "prefijo_sub_github" {
  type        = string
  description = "Prefijo del claim sub que GitHub emite para el repositorio. Con identificador inmutable es repo:<dueño>@<id>/<repo>@<id>; se obtiene con: gh api repos/<dueño>/<repo>/actions/oidc/customization/sub --jq .sub_claim_prefix. Vacío: repo:<repositorio_github>."
  default     = ""

  validation {
    condition     = var.prefijo_sub_github == "" || can(regex("^repo:[A-Za-z0-9._-]+(@[0-9]+)?/[A-Za-z0-9._-]+(@[0-9]+)?$", var.prefijo_sub_github))
    error_message = "Debe tener la forma repo:<dueño>@<id>/<repo>@<id> (los @<id> son opcionales), sin comodines."
  }
}

variable "crear_proveedor_oidc" {
  type        = bool
  description = "Crear el proveedor OIDC de GitHub. Una cuenta solo admite uno: ponerlo en false si ya existe."
  default     = true
}

variable "arn_bucket_estado" {
  type        = string
  description = "ARN del bucket de estado de Terraform."
}

variable "arn_clave_estado" {
  type        = string
  description = "ARN de la clave KMS que cifra el estado."
}

variable "etiquetas_comunes" {
  type        = map(string)
  description = "Etiquetas obligatorias del proyecto (Project, Env, Owner)."
  default     = {}
}

variable "entornos_despliegue" {
  type        = set(string)
  description = "Entornos con rol de despliegue propio. Cada nombre es a la vez el GitHub Environment cuyos jobs pueden asumirlo (en Settings > Environments: solo la rama main y, en qa y prod, revisores obligatorios: AWS solo ve el nombre del environment, no la rama)."
  # prod queda fuera hasta revisar sus permisos, la protección de su environment y quién aprueba (docs/habilitar-prod.md).
  default = ["dev", "qa"]

  validation {
    condition     = length(var.entornos_despliegue) > 0 && alltrue([for e in var.entornos_despliegue : can(regex("^[a-z0-9]+$", e))])
    error_message = "Cada entorno va en minúsculas y números, sin guiones ni comodines: el prefijo hcm-<entorno>- no puede solaparse con el de otro."
  }
}

variable "prefijos_entornos" {
  type        = map(string)
  description = "Prefijo de los recursos de un entorno cuando no es <proyecto>-<entorno>. dev conserva \"hcm\": cambiarlo reemplazaría sus recursos con datos. Debe coincidir con local.prefijo de infra/envs/<entorno>."
  default     = { dev = "hcm" }

  validation {
    condition     = alltrue([for p in values(var.prefijos_entornos) : can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", p))])
    error_message = "Los prefijos van en minúsculas, números y guiones, sin comodines."
  }
}

variable "prefijo_rol_despliegue" {
  type        = string
  description = "Los roles de despliegue se llaman <prefijo>-<entorno>."
  default     = "lab09-github-actions"
}

variable "raiz_estado" {
  type        = string
  description = "Raíz de las claves de estado: cada entorno guarda el suyo en <raíz>/<entorno>/terraform.tfstate."
  default     = "lab09"

  validation {
    condition     = can(regex("^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*$", var.raiz_estado))
    error_message = "La raíz del estado no puede llevar comodines ni empezar o terminar con barra."
  }
}

variable "region" {
  type        = string
  description = "Región de AWS donde se despliega el laboratorio: la política de despliegue solo permite servicios regionales en ella."
  default     = "us-east-2"
}

variable "dominio" {
  type        = string
  description = "Dominio de la zona compartida. Cada entorno solo puede escribir sus registros: prod, la raíz y origen.<dominio>; dev y qa, <entorno>.<dominio> y lo que cuelga de él. Vacío: ningún rol toca Route 53."
  default     = ""
}

variable "arn_zona_dns" {
  type        = string
  description = "ARN de la zona de Route 53 del proyecto."
  default     = ""

  validation {
    condition     = (var.arn_zona_dns == "") == (var.dominio == "")
    error_message = "dominio y arn_zona_dns van juntos."
  }
}

variable "entorno_raiz" {
  type        = string
  description = "Entorno que publica en la raíz del dominio."
  default     = "prod"
}

variable "usar_limite_permisos" {
  type        = bool
  description = "Crea el límite de permisos y obliga al rol de despliegue a ponérselo a cada rol que cree o modifique. Encenderlo junto con nombre_limite_permisos en los entornos (docs/limite-de-permisos.md)."
  default     = false
}
