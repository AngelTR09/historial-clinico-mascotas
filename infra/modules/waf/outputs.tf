output "arn" {
  description = "ARN del Web ACL, para asociarlo a la distribución de CloudFront."
  value       = aws_wafv2_web_acl.borde.arn
}
