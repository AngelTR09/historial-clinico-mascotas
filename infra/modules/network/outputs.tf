output "id_vpc" {
  description = "ID de la VPC."
  value       = aws_vpc.principal.id
}

output "ids_subredes_publicas" {
  description = "Subredes públicas (ALB y tareas Fargate), una por zona."
  value       = aws_subnet.publica[*].id
}

output "ids_subredes_privadas" {
  description = "Subredes privadas (RDS y Lambdas), una por zona."
  value       = aws_subnet.privada[*].id
}

output "id_sg_alb" {
  description = "Grupo de seguridad del ALB."
  value       = aws_security_group.alb.id
}

output "id_sg_api" {
  description = "Grupo de seguridad de las tareas de la API."
  value       = aws_security_group.api.id
}

output "id_sg_db" {
  description = "Grupo de seguridad de RDS."
  value       = aws_security_group.db.id
}

output "id_sg_funciones" {
  description = "Grupo de seguridad de las Lambdas dentro de la VPC."
  value       = aws_security_group.funciones.id
}

output "dependencias_api" {
  description = "Todo lo que la API privada necesita antes de arrancar (endpoints y reglas). El módulo computo espera a que exista antes de crear o mover el servicio."
  value = concat(
    [for e in aws_vpc_endpoint.interfaz : e.id],
    [aws_vpc_endpoint.s3.id, aws_vpc_endpoint.dynamodb.id, aws_vpc_security_group_ingress_rule.endpoints_desde_api.id],
    aws_vpc_security_group_egress_rule.api_hacia_endpoints[*].id,
    aws_vpc_security_group_egress_rule.api_hacia_s3[*].id,
    aws_vpc_security_group_egress_rule.api_hacia_dynamodb[*].id,
    aws_route_table_association.privada[*].id,
  )
}
