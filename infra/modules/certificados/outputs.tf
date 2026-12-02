output "arn_certificado_web" {
  description = "Certificado de us-east-1 para CloudFront, ya validado."
  value       = aws_acm_certificate_validation.web.certificate_arn
}

output "arn_certificado_origen" {
  description = "Certificado regional para el listener HTTPS del ALB, ya validado."
  value       = aws_acm_certificate_validation.origen.certificate_arn
}

output "nombre_origen" {
  description = "Nombre con el que CloudFront habla con el ALB (cubierto por el certificado de origen)."
  value       = local.nombre_origen
}
