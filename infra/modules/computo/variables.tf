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

variable "id_vpc" {
  type        = string
  description = "ID de la VPC."
}

variable "ids_subredes_publicas" {
  type        = list(string)
  description = "Subredes públicas (una por zona) para el ALB, y para las tareas mientras tareas_privadas sea false."
}

variable "ids_subredes_privadas" {
  type        = list(string)
  description = "Subredes privadas (una por zona) para las tareas cuando tareas_privadas es true."
  default     = []
}

variable "tareas_privadas" {
  type        = bool
  description = "Las tareas corren en las subredes privadas y sin IP pública. Exige los endpoints de la VPC (módulo network, api_privada)."
  default     = false

  validation {
    condition     = !var.tareas_privadas || length(var.ids_subredes_privadas) >= 2
    error_message = "Con tareas privadas hacen falta las subredes privadas de las dos zonas."
  }
}

variable "dependencias_red" {
  type        = list(string)
  description = "Identificadores de los recursos de red que deben existir antes de crear o mover el servicio (network.dependencias_api)."
  default     = []
}

variable "id_sg_alb" {
  type        = string
  description = "Grupo de seguridad del ALB."
}

variable "id_sg_api" {
  type        = string
  description = "Grupo de seguridad de las tareas de la API."
}

variable "arn_clave_datos" {
  type        = string
  description = "ARN de la clave KMS de datos (logs, ECR y descifrado de secretos)."
}

variable "etiqueta_imagen" {
  type        = string
  description = "Etiqueta de la imagen de la API en ECR (el CI usa el SHA del commit; las etiquetas son inmutables)."
  default     = "inicial"
}

variable "arquitectura" {
  type        = string
  description = "Arquitectura de la imagen: la que construye el runner de GitHub (X86_64) o ARM64."
  default     = "X86_64"

  validation {
    condition     = contains(["X86_64", "ARM64"], var.arquitectura)
    error_message = "Usar X86_64 o ARM64."
  }
}

variable "cpu" {
  type        = number
  description = "Unidades de CPU de la tarea Fargate."
  default     = 256
}

variable "memoria" {
  type        = number
  description = "Memoria de la tarea Fargate en MiB."
  default     = 512
}

variable "tareas_minimas" {
  type        = number
  description = "Mínimo de tareas. 2 (una por zona) en exposición y pruebas para cumplir RNF 08 y 11; 1 el resto del tiempo."
  default     = 1

  validation {
    condition     = var.tareas_minimas >= 1
    error_message = "Debe haber al menos una tarea."
  }
}

variable "tareas_maximas" {
  type        = number
  description = "Máximo de tareas del autoescalado."
  default     = 4
}

variable "solicitudes_por_tarea" {
  type        = number
  description = "Solicitudes por tarea que disparan el escalado (RNF 10)."
  default     = 200
}

variable "proteccion_alb" {
  type        = bool
  description = "deletion_protection del ALB. true en prod, false en dev."
  default     = true
}

variable "dias_logs" {
  type        = number
  description = "Días de retención de los logs de la API."
  default     = 365
}

variable "variables_entorno" {
  type        = map(string)
  description = "Variables de entorno NO secretas de la API (nombre => valor)."
  default     = {}
}

variable "secretos_entorno" {
  type        = map(string)
  description = "Secretos como variables de entorno (nombre => ARN del secreto, con :clave:: para un campo JSON)."
  default     = {}
}

variable "arn_bucket_evidencias" {
  type        = string
  description = "Bucket de evidencias al que la API firma URLs de subida."
}

variable "arns_tablas_dynamodb" {
  type        = list(string)
  description = "Tablas DynamoDB que la API lee y escribe."
}

variable "arns_colas" {
  type        = list(string)
  description = "Colas SQS a las que la API envía mensajes."
}

variable "arns_identidades_ses" {
  type        = list(string)
  description = "Identidades de SES desde las que la API envía el código de verificación del login."
  default     = []
}

variable "arns_temas_sns" {
  type        = list(string)
  description = "Temas SNS en los que la API publica notificaciones."
  default     = []
}

variable "arns_secretos" {
  type        = list(string)
  description = "Secretos que la tarea puede leer."
}

variable "forzar_borrado" {
  type        = bool
  description = "Permite que terraform destroy borre el repositorio de imágenes aunque tenga imágenes aunque tenga contenido. Solo true en dev (sin él el destroy falla); en prod siempre false y una política OPA lo impide."
  default     = false
}

variable "https" {
  type        = bool
  description = "El ALB escucha solo en HTTPS (443) con arn_certificado; sin esto, en HTTP (80)."
  default     = false

  validation {
    condition     = !var.https || var.arn_certificado != null
    error_message = "Para escuchar en HTTPS hace falta el certificado regional (arn_certificado)."
  }
}

variable "arn_certificado" {
  type        = string
  description = "Certificado de ACM, en la región del ALB, del nombre con el que CloudFront le habla."
  default     = null
}

variable "arns_grupos_usuarios" {
  type        = list(string)
  description = "User pools de Cognito en los que la API pone a cada usuario en el grupo de su rol. Vacío con la autenticación local."
  default     = []
}

variable "trazado_api" {
  type        = bool
  description = "Agrega a la tarea el colector de AWS Distro for OpenTelemetry, enciende el trazado de la API y le permite escribir en X-Ray. X-Ray cobra por traza."
  default     = false
}

variable "imagen_colector" {
  type        = string
  description = "Imagen del colector, con versión fija (etiqueta o digest). Con tareas privadas tiene que estar en un repositorio privado de ECR: sin NAT no se llega al registro público."
  default     = ""

  validation {
    condition     = !var.trazado_api || can(regex("(@sha256:[0-9a-f]{64}|:[A-Za-z0-9_][A-Za-z0-9_.-]*)$", var.imagen_colector)) && !endswith(var.imagen_colector, ":latest")
    error_message = "Con trazado_api hace falta imagen_colector con una versión fija: ni vacía ni :latest."
  }

  validation {
    condition     = !(var.trazado_api && var.tareas_privadas) || can(regex("^[0-9]{12}\\.dkr\\.ecr\\.[a-z0-9-]+\\.amazonaws\\.com/", var.imagen_colector))
    error_message = "Con tareas privadas la imagen del colector tiene que estar en un repositorio privado de ECR."
  }
}

variable "muestreo_trazas" {
  type        = number
  description = "Proporción de solicitudes de la API que se trazan (0 a 1)."
  default     = 0.1

  validation {
    condition     = var.muestreo_trazas >= 0 && var.muestreo_trazas <= 1
    error_message = "El muestreo va de 0 a 1."
  }
}

variable "parametros_entorno" {
  type        = map(string)
  description = "Configuración que la tarea lee de Parameter Store al arrancar (nombre de la variable => ARN del parámetro). Un nombre no puede estar también en variables_entorno. Cambiar el valor exige un despliegue nuevo de la API."
  default     = {}

  validation {
    condition     = length(setintersection(keys(var.parametros_entorno), keys(var.variables_entorno))) == 0
    error_message = "Una variable llega por variables_entorno o por parametros_entorno, no por las dos."
  }
}

variable "nombre_limite_permisos" {
  type        = string
  description = "Política que acota los roles de este módulo (la crea el bootstrap con usar_limite_permisos). Vacío: los roles no llevan límite."
  default     = ""
}

variable "id_bucket_logs" {
  type        = string
  description = "Bucket que recibe los logs de acceso del ALB (módulo logs-acceso, con registrar_alb)."
}
