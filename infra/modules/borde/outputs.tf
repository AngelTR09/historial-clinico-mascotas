output "dominio_cloudfront" {
  description = "Dominio HTTPS de la web y la API."
  value       = aws_cloudfront_distribution.principal.domain_name
}

output "id_distribucion" {
  description = "ID de la distribución (para invalidar la caché en el despliegue)."
  value       = aws_cloudfront_distribution.principal.id
}

output "nombre_bucket_web" {
  description = "Bucket donde el despliegue sube el build de Vite."
  value       = aws_s3_bucket.web.id
}

output "dominio_publico" {
  description = "Dirección por la que entran las personas: el dominio propio o, sin él, el de CloudFront."
  value       = var.dominio == "" ? aws_cloudfront_distribution.principal.domain_name : var.dominio
}

output "zona_distribucion" {
  description = "Zona alojada de CloudFront, para el registro de alias."
  value       = aws_cloudfront_distribution.principal.hosted_zone_id
}

output "arn_bucket_web" {
  description = "ARN del bucket de la web."
  value       = aws_s3_bucket.web.arn
}
