output "id_zona" {
  description = "ID de la zona: va en id_zona_dns de cada entorno."
  value       = aws_route53_zone.principal.zone_id
}

output "arn_zona" {
  description = "ARN de la zona, para acotar el permiso de los roles de despliegue."
  value       = aws_route53_zone.principal.arn
}

output "servidores_de_nombres" {
  description = "Servidores de nombres que hay que poner en el registrador del dominio."
  value       = aws_route53_zone.principal.name_servers
}
