variable "region" {
  type        = string
  description = "Región de AWS de todo el laboratorio (us-east-2, definida por el responsable del proyecto), también la del bucket de estado."
  default     = "us-east-2"
}

variable "owner" {
  type        = string
  description = "Responsable del entorno; va en la etiqueta Owner."
}

variable "correos_alerta" {
  type        = list(string)
  description = "Correos que reciben las alertas operativas (CloudWatch vía SNS)."
}

variable "multi_az" {
  type        = bool
  description = "Réplica de RDS en otra zona. Encender solo en exposición y pruebas (RNF 05 y 11): duplica el costo de la base."
  default     = false
}

variable "tareas_minimas" {
  type        = number
  description = "Mínimo de tareas de la API. 2 (una por zona) en exposición y pruebas (RNF 08); 1 el resto del tiempo."
  default     = 1
}

variable "etiqueta_imagen" {
  type        = string
  description = "Etiqueta de la imagen de la API en ECR; el despliegue pasa el SHA del commit."
  default     = "inicial"
}

variable "correo_remitente" {
  type        = string
  description = "Correo desde el que SES envía los códigos de login y los recordatorios. Se verifica en SES: AWS le manda un enlace que hay que abrir."

  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.correo_remitente))
    error_message = "correo_remitente debe ser un correo válido."
  }
}

variable "correos_ses_prueba" {
  type        = list(string)
  description = "Destinatarios que también se verifican en SES. Solo hacen falta mientras la cuenta esté en sandbox."
  default     = []
}

variable "ids_cuentas_permitidas" {
  type        = list(string)
  description = "Cuentas de AWS contra las que se permite operar; Terraform se niega a seguir en cualquier otra. Vacía: sin restricción (CI la llena con la variable AWS_ACCOUNT_ID)."
  default     = []

  validation {
    condition     = alltrue([for id in var.ids_cuentas_permitidas : can(regex("^[0-9]{12}$", id))])
    error_message = "Cada cuenta debe ser un identificador de 12 dígitos."
  }
}

variable "correo_api" {
  type        = string
  description = "Cómo envía correo la API: \"directo\" (llama a SES) o \"cola\" (lo encola y lo envía la Lambda notificador). Con la API en subred privada sin endpoint de SES hace falta \"cola\"."
  default     = "directo"

  validation {
    condition     = contains(["directo", "cola"], var.correo_api)
    error_message = "correo_api debe ser \"directo\" o \"cola\"."
  }
}

variable "api_privada" {
  type        = bool
  description = "ECS Fargate en las subredes privadas, sin IP pública ni NAT. Agrega endpoints de interfaz que cobran por hora y por zona: habilitar solo con el costo aprobado (docs/adr/0001-api-en-subredes-privadas.md) y con el correo resuelto (correo_api = \"cola\" o servicio_endpoint_correo)."
  default     = false
}

variable "servicio_endpoint_correo" {
  type        = string
  description = "Solo si la API privada envía correo directamente: nombre corto del endpoint de SES comprobado en la consola. Vacío con correo_api = \"cola\"."
  default     = ""
}

variable "dominio" {
  type        = string
  description = "Dominio propio de este entorno (la raíz del dominio del proyecto). Vacío: se usa el dominio de CloudFront y el tramo CloudFront-ALB va por HTTP. PENDIENTE: el equipo debe tener el dominio (docs/adr/0002-waf-dominio-y-tls.md)."
  default     = ""

  validation {
    condition     = var.dominio == "" || var.id_zona_dns != ""
    error_message = "Con dominio hay que indicar id_zona_dns (salida del bootstrap)."
  }
}

variable "id_zona_dns" {
  type        = string
  description = "ID de la zona de Route 53 del proyecto (salida id_zona_dns del bootstrap)."
  default     = ""
}

variable "habilitar_waf" {
  type        = bool
  description = "Crea el Web ACL en us-east-1 y lo asocia a CloudFront. Cobra por mes y por regla: habilitar con el costo aprobado (docs/adr/0002-waf-dominio-y-tls.md)."
  default     = false
}

variable "autenticacion" {
  type        = string
  description = "\"local\" (JWT firmado por la API) o \"cognito\". Con \"cognito\" la web inicia sesión contra el user pool y cada persona necesita registrarse allí; probar antes la conexión de la API privada con Cognito (docs/adr/0003-autenticacion-con-cognito.md)."
  default     = "local"

  validation {
    condition     = contains(["local", "cognito"], var.autenticacion)
    error_message = "autenticacion debe ser \"local\" o \"cognito\"."
  }
}

variable "endpoint_cognito" {
  type        = bool
  description = "Endpoint cognito-idp para la API privada con Cognito. Cobra por hora y por zona; sin comprobar que sirva el JWKS."
  default     = false
}

variable "carga_masiva_habilitada" {
  type        = bool
  description = "Carga masiva de albergues (segundo incremento, en gris en el PMV): crea su Lambda y la API acepta POST /pets/bulk. Apagada, la ruta responde 503."
  default     = false
}

variable "ocr_habilitado" {
  type        = bool
  description = "OCR de evidencias con Textract (segundo incremento, en gris en el PMV): crea la Lambda, su endpoint y enciende OCR_ENABLED. Textract cobra por página y el endpoint por hora: habilitar con el costo aprobado."
  default     = false
}

variable "trazado_xray" {
  type        = bool
  description = "Trazado de X-Ray en las Lambdas (la API de ECS usa trazado_api). El alcance del PMV lo deja fuera (docs/adr/0004-cloudtrail-y-xray.md)."
  default     = false
}

variable "trazado_api" {
  type        = bool
  description = "Trazado de X-Ray en la API: colector junto a la tarea y, con la API privada, endpoint de X-Ray. El alcance del PMV lo deja fuera (docs/adr/0004-cloudtrail-y-xray.md)."
  default     = false
}

variable "imagen_colector" {
  type        = string
  description = "Imagen del colector de AWS Distro for OpenTelemetry con versión fija. PENDIENTE: el equipo elige la versión y, con la API privada, la copia a su ECR (docs/adr/0004-cloudtrail-y-xray.md)."
  default     = ""
}

variable "muestreo_trazas" {
  type        = number
  description = "Proporción de solicitudes de la API que se trazan (0 a 1)."
  default     = 0.1
}

variable "leer_parametros_ssm" {
  type        = bool
  description = "La tarea de la API recibe su configuración no secreta (OCR_ENABLED) desde Parameter Store; con la API privada crea además el endpoint de Systems Manager (docs/coherencia-diagrama.md)."
  default     = false
}

variable "nombre_limite_permisos" {
  type        = string
  description = "\"hcm-limite-permisos\" para que los roles del entorno lleven el límite de permisos; antes hay que aplicar el bootstrap con usar_limite_permisos (docs/limite-de-permisos.md)."
  default     = ""

  validation {
    condition     = contains(["", "hcm-limite-permisos"], var.nombre_limite_permisos)
    error_message = "Usar \"\" o \"hcm-limite-permisos\"."
  }
}
