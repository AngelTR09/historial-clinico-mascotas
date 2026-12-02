# Lo que necesitan los workflows de despliegue (.github/workflows/deploy.yml) y las personas que
# operan el entorno. Ninguna salida contiene secretos.

output "dominio_cloudfront" {
  description = "Dirección pública de la aplicación (web y /api)."
  value       = module.borde.dominio_cloudfront
}

output "id_distribucion" {
  description = "Distribución de CloudFront a invalidar tras publicar la web."
  value       = module.borde.id_distribucion
}

output "nombre_bucket_web" {
  description = "Bucket de la web estática (destino del build de Vite)."
  value       = module.borde.nombre_bucket_web
}

output "url_repositorio_ecr" {
  description = "Repositorio donde se sube la imagen de la API."
  value       = module.computo.url_repositorio_ecr
}

output "nombre_cluster" {
  description = "Clúster de ECS de la API."
  value       = module.computo.nombre_cluster
}

output "nombre_servicio" {
  description = "Servicio de ECS de la API."
  value       = module.computo.nombre_servicio
}

output "prefijo_recursos" {
  description = "Prefijo de todos los recursos del entorno; los scripts de despliegue lo usan para nombrar secretos y funciones."
  value       = local.prefijo
}

output "dominio_publico" {
  description = "Dirección por la que entran las personas (dominio propio o el de CloudFront): contra ella corre la prueba de humo."
  value       = module.borde.dominio_publico
}

output "funciones_lambda" {
  description = "Funciones desplegadas: las que el despliegue debe actualizar."
  value       = keys(module.trabajadores.nombres_funciones)
}
