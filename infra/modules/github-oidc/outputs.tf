output "arn_rol_plan" {
  description = "ARN del rol de solo lectura para terraform plan en pull requests (variable de GitHub AWS_PLAN_ROLE_ARN)."
  value       = aws_iam_role.plan.arn
}

output "arns_roles_despliegue" {
  description = "ARN del rol de despliegue de cada entorno: va en la variable AWS_ROLE_ARN del GitHub Environment del mismo nombre."
  value       = { for entorno, rol in aws_iam_role.despliegue : entorno => rol.arn }
}

output "arn_limite_permisos" {
  description = "ARN del límite de permisos de los roles del proyecto; null si está apagado."
  value       = one(aws_iam_policy.limite_permisos[*].arn)
}
