output "nombre_bucket_estado" {
  description = "Valor de la variable de GitHub TF_STATE_BUCKET y de bucket en backend.hcl."
  value       = module.estado.nombre_bucket_estado
}

output "arn_rol_plan" {
  description = "Valor de la variable de GitHub AWS_PLAN_ROLE_ARN."
  value       = module.github_oidc.arn_rol_plan
}

output "arns_roles_despliegue" {
  description = "Valor de la variable AWS_ROLE_ARN de cada GitHub Environment (dev, qa, prod): cada rol solo lo asume el suyo."
  value       = module.github_oidc.arns_roles_despliegue
}

output "arn_clave_estado" {
  description = "Valor de kms_key_id en backend.hcl: con él el estado se cifra con la clave propia y no con la de S3."
  value       = module.estado.arn_clave_estado
}

output "id_zona_dns" {
  description = "Valor de id_zona_dns de cada entorno (vacío sin dominio)."
  value       = var.dominio == "" ? "" : module.zona_dns[0].id_zona
}

output "servidores_de_nombres" {
  description = "Servidores de nombres que hay que delegar en el registrador (vacío sin dominio)."
  value       = var.dominio == "" ? [] : module.zona_dns[0].servidores_de_nombres
}
