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

variable "dns_alb" {
  type        = string
  description = "DNS del ALB, origen de la API."
}

variable "nombre_bucket_evidencias" {
  type        = string
  description = "Bucket de evidencias: se le agrega CORS para subir desde el dominio de CloudFront."
}

variable "arn_waf" {
  type        = string
  description = "ARN del Web ACL de alcance CLOUDFRONT (módulo waf). null: la distribución queda sin WAF."
  default     = null
}

variable "clase_de_precio" {
  type        = string
  description = "Clase de precio de CloudFront."
  default     = "PriceClass_100"
}

variable "forzar_borrado" {
  type        = bool
  description = "Permite que terraform destroy borre el bucket de la web aunque tenga contenido. Solo true en dev (sin él el destroy falla); en prod siempre false y una política OPA lo impide."
  default     = false
}

variable "dominio" {
  type        = string
  description = "Dominio propio de la distribución. Vacío: se usa el de CloudFront con su certificado por defecto."
  default     = ""

  validation {
    condition     = var.dominio == "" || (var.arn_certificado != null && var.nombre_origen != null)
    error_message = "Con dominio propio hacen falta el certificado de us-east-1 (arn_certificado) y el nombre de origen del ALB (nombre_origen)."
  }
}

variable "arn_certificado" {
  type        = string
  description = "Certificado de ACM en us-east-1 que cubre el dominio."
  default     = null
}

variable "nombre_origen" {
  type        = string
  description = "Nombre del ALB cubierto por su certificado: CloudFront le habla por HTTPS usando este nombre."
  default     = null
}

variable "id_bucket_logs" {
  type        = string
  description = "Bucket que recibe los logs de acceso de S3 (módulo logs-acceso). Obligatorio: sin él no queda evidencia de quién leyó o borró objetos con credenciales de AWS (CKV_AWS_18)."
}

variable "dominio_bucket_logs_cloudfront" {
  type        = string
  description = "Dominio del bucket que recibe el registro estándar de CloudFront (módulo logs-acceso, con registrar_cloudfront)."
}
