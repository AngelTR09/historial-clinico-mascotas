output "arn_trail" {
  description = "ARN del trail de la cuenta."
  value       = aws_cloudtrail.cuenta.arn
}

output "nombre_bucket_registros" {
  description = "Bucket donde quedan los registros de CloudTrail."
  value       = aws_s3_bucket.registros.id
}
