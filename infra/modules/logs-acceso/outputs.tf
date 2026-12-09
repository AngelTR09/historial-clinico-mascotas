# Las salidas esperan a la política (y a la ACL): quien las usa enciende un registro, y AWS rechaza
# encenderlo si el destino todavía no le deja escribir.
output "id_bucket_logs" {
  description = "Nombre del bucket de logs: es el destino de aws_s3_bucket_logging y de los logs de acceso del ALB."
  value       = aws_s3_bucket.logs.id

  depends_on = [aws_s3_bucket_policy.logs]
}

output "arn_bucket_logs" {
  description = "ARN del bucket de logs: es el destino de los logs de flujo de la VPC."
  value       = aws_s3_bucket.logs.arn

  depends_on = [aws_s3_bucket_policy.logs]
}

output "dominio_bucket_logs" {
  description = "Dominio del bucket de logs: es el destino del registro estándar de CloudFront."
  value       = aws_s3_bucket.logs.bucket_domain_name

  depends_on = [aws_s3_bucket_policy.logs, aws_s3_bucket_acl.cloudfront]
}
