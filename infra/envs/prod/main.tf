# Este entorno solo llama módulos de ../../modules (convención del proyecto: sin recursos sueltos).
# dev, qa y prod tienen la misma estructura; solo cambian el nombre, las protecciones (local.proteger) y
# los valores por defecto de variables.tf.

locals {
  # Todos los recursos del entorno llevan su prefijo: dev, qa y prod comparten cuenta y sus nombres no pueden
  # chocar. dev conserva "hcm", el nombre que tenía cuando era el único entorno: cambiarlo haría que Terraform
  # reemplazara la base, los buckets y los secretos de cifrado, con pérdida de datos (docs/migracion-dev.md).
  prefijo = "hcm-prod"

  etiquetas = {
    Project = "hcm"
    Env     = "prod"
    Owner   = var.owner
  }

  # dev se puede destruir sin snapshot ni protecciones; prod nunca (deletion_protection y snapshot final).
  proteger = true
}

module "red" {
  source = "../../modules/network"

  nombre_proyecto = local.prefijo

  etiquetas_comunes = local.etiquetas

  api_privada              = var.api_privada
  correo_por_cola          = var.correo_api == "cola"
  servicio_endpoint_correo = var.servicio_endpoint_correo
  alb_https                = var.dominio != ""
  endpoint_cognito         = var.endpoint_cognito && var.autenticacion == "cognito"
  endpoint_xray            = var.trazado_api
  endpoint_parametros      = var.leer_parametros_ssm
  endpoint_textract        = var.ocr_habilitado
}

module "seguridad" {
  source = "../../modules/seguridad"

  nombre_proyecto = local.prefijo

  etiquetas_comunes          = local.etiquetas
  dias_recuperacion_secretos = local.proteger ? 7 : 0

  # OCR_ENABLED=false por defecto en TODOS los entornos (política de costos del proyecto): lo enciende ocr_habilitado.
  parametros = {
    OCR_ENABLED = tostring(var.ocr_habilitado)
  }
}

# Destino de los logs de acceso de los buckets de la web y de las evidencias (CKV_AWS_18) y del ALB (CKV_AWS_91).
# Cada uno escribe bajo su prefijo.
module "logs_acceso" {
  source = "../../modules/logs-acceso"

  nombre_proyecto = local.prefijo

  proposito           = "datos"
  forzar_borrado      = !local.proteger
  etiquetas_comunes   = local.etiquetas
  arns_buckets_origen = [module.datos.arn_bucket_evidencias, module.borde.arn_bucket_web]
  registrar_alb       = true
}

# Destino del registro estándar de CloudFront (CKV_AWS_86). Va aparte porque CloudFront escribe con
# una ACL y ese bucket no puede tenerlas desactivadas, como sí las tienen todos los demás.
module "logs_borde" {
  source = "../../modules/logs-acceso"

  nombre_proyecto = local.prefijo

  proposito            = "borde"
  forzar_borrado       = !local.proteger
  etiquetas_comunes    = local.etiquetas
  registrar_cloudfront = true
}

module "datos" {
  source = "../../modules/datos"

  nombre_proyecto = local.prefijo

  id_bucket_logs = module.logs_acceso.id_bucket_logs

  forzar_borrado        = !local.proteger
  etiquetas_comunes     = local.etiquetas
  arn_clave_datos       = module.seguridad.arn_clave_datos
  ids_subredes_privadas = module.red.ids_subredes_privadas
  id_sg_db              = module.red.id_sg_db
  multi_az              = var.multi_az
  # El plan gratuito de AWS rechaza más de 1 día de respaldos (FreeTierRestrictionError). El respaldo continuo de
  # AWS Backup (módulo respaldo) sigue activo. Al pasar a un plan de pago, subirlo a 7 y exigirlo en seguridad.rego.
  dias_retencion_respaldos  = 1
  proteccion_contra_borrado = local.proteger
  omitir_snapshot_final     = !local.proteger
}

module "mensajeria" {
  source = "../../modules/mensajeria"

  nombre_proyecto = local.prefijo

  etiquetas_comunes = local.etiquetas
  arn_clave_datos   = module.seguridad.arn_clave_datos
  correos_alerta    = var.correos_alerta

  correo_remitente   = var.correo_remitente
  correos_ses_prueba = var.correos_ses_prueba
}

module "identidad" {
  source = "../../modules/identidad"

  nombre_proyecto = local.prefijo

  etiquetas_comunes         = local.etiquetas
  proteccion_contra_borrado = local.proteger ? "ACTIVE" : "INACTIVE"
}

module "computo" {
  source = "../../modules/computo"

  nombre_limite_permisos = var.nombre_limite_permisos

  nombre_proyecto = local.prefijo

  id_bucket_logs = module.logs_acceso.id_bucket_logs

  forzar_borrado        = !local.proteger
  etiquetas_comunes     = local.etiquetas
  id_vpc                = module.red.id_vpc
  ids_subredes_publicas = module.red.ids_subredes_publicas
  ids_subredes_privadas = module.red.ids_subredes_privadas
  tareas_privadas       = var.api_privada
  dependencias_red      = module.red.dependencias_api
  id_sg_alb             = module.red.id_sg_alb
  id_sg_api             = module.red.id_sg_api
  arn_clave_datos       = module.seguridad.arn_clave_datos
  etiqueta_imagen       = var.etiqueta_imagen
  tareas_minimas        = var.tareas_minimas
  proteccion_alb        = local.proteger
  https                 = var.dominio != ""
  arn_certificado       = one(module.certificados[*].arn_certificado_origen)

  arn_bucket_evidencias = module.datos.arn_bucket_evidencias
  arns_tablas_dynamodb  = [module.datos.arn_tabla_perfil_publico]
  arns_colas            = values(module.mensajeria.arns_colas)
  arns_secretos         = concat(values(module.seguridad.arns_secretos_api), [module.datos.arn_secreto_bd])
  arns_identidades_ses  = module.mensajeria.arns_identidades_ses

  # config.js arma DATABASE_URL desde DB_* (DB_USER y DB_PASSWORD llegan como secretos) y,
  # con PROVEEDOR=aws, exige el bucket, la tabla, el tema y la cola que se pasan aquí.
  variables_entorno = merge({
    PROVEEDOR               = "aws"
    PORT                    = "3000"
    URL_COLA_OCR            = module.mensajeria.urls_colas["ocr"]
    DB_HOST                 = module.datos.direccion_rds
    DB_PORT                 = "5432"
    DB_NAME                 = "hcm"
    TABLA_PERFIL_PUBLICO    = module.datos.nombre_tabla_perfil_publico
    BUCKET_EVIDENCIAS       = module.datos.nombre_bucket_evidencias
    COGNITO_GRUPO           = module.identidad.id_grupo_usuarios
    COGNITO_CLIENTE         = module.identidad.id_cliente_web
    COGNITO_EMISOR          = module.identidad.emisor
    CORREO_REMITENTE        = var.correo_remitente
    CORREO_CANAL            = var.correo_api == "cola" ? "cola" : "ses"
    PROVEEDOR_AUTENTICACION = var.autenticacion
    CARGA_MASIVA_ENABLED    = tostring(var.carga_masiva_habilitada)
    URL_COLA_CARGA_MASIVA   = module.mensajeria.urls_colas["carga-masiva"]
    URL_COLA_CORREO         = module.mensajeria.urls_colas["correo"]
    URL_COLA_NORMALIZACION  = module.mensajeria.urls_colas["normalizacion"]
    URL_COLA_PROYECCION     = module.mensajeria.urls_colas["proyeccion"]
    # Con leer_parametros_ssm, OCR_ENABLED llega desde Parameter Store (parametros_entorno).
  }, var.leer_parametros_ssm ? {} : { OCR_ENABLED = tostring(var.ocr_habilitado) })

  # JWT_SECRET firma la sesión local (autenticacion = "local") y, siempre, el acceso del veterinario a una
  # mascota (RN 10).
  secretos_entorno = {
    DOC_ENCRYPTION_KEY = module.seguridad.arns_secretos_api["doc-encryption-key"]
    DOC_HMAC_PEPPER    = module.seguridad.arns_secretos_api["doc-hmac-pepper"]
    JWT_SECRET         = module.seguridad.arns_secretos_api["firma-acceso-vet"]
    DB_USER            = "${module.datos.arn_secreto_bd}:username::"
    DB_PASSWORD        = "${module.datos.arn_secreto_bd}:password::"
  }

  parametros_entorno   = var.leer_parametros_ssm ? module.seguridad.arns_parametros : {}
  arns_grupos_usuarios = var.autenticacion == "cognito" ? [module.identidad.arn_grupo_usuarios] : []
  trazado_api          = var.trazado_api
  imagen_colector      = var.imagen_colector
  muestreo_trazas      = var.muestreo_trazas
}

module "borde" {
  source = "../../modules/borde"

  nombre_proyecto = local.prefijo

  id_bucket_logs = module.logs_acceso.id_bucket_logs

  dominio_bucket_logs_cloudfront = module.logs_borde.dominio_bucket_logs

  forzar_borrado           = !local.proteger
  etiquetas_comunes        = local.etiquetas
  dns_alb                  = module.computo.dns_alb
  nombre_bucket_evidencias = module.datos.nombre_bucket_evidencias
  arn_waf                  = one(module.waf[*].arn)
  dominio                  = var.dominio
  arn_certificado          = one(module.certificados[*].arn_certificado_web)
  nombre_origen            = one(module.certificados[*].nombre_origen)
}

# Borde con dominio propio y WAF. Los tres módulos quedan apagados hasta que el equipo confirme el dominio y el costo.
module "waf" {
  count  = var.habilitar_waf ? 1 : 0
  source = "../../modules/waf"

  providers = {
    aws.us_east_1 = aws.us_east_1
  }

  nombre_proyecto   = local.prefijo
  etiquetas_comunes = local.etiquetas
}

module "certificados" {
  count  = var.dominio == "" ? 0 : 1
  source = "../../modules/certificados"

  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  nombre_proyecto   = local.prefijo
  etiquetas_comunes = local.etiquetas
  dominio           = var.dominio
  id_zona           = var.id_zona_dns
}

module "dns" {
  count  = var.dominio == "" ? 0 : 1
  source = "../../modules/dns"

  dominio           = var.dominio
  id_zona           = var.id_zona_dns
  nombre_origen     = module.certificados[0].nombre_origen
  dns_alb           = module.computo.dns_alb
  zona_alb          = module.computo.zona_alb
  dns_distribucion  = module.borde.dominio_cloudfront
  zona_distribucion = module.borde.zona_distribucion
}

module "trabajadores" {
  source = "../../modules/trabajadores"

  nombre_limite_permisos = var.nombre_limite_permisos

  nombre_proyecto = local.prefijo

  etiquetas_comunes           = local.etiquetas
  ids_subredes_privadas       = module.red.ids_subredes_privadas
  id_sg_funciones             = module.red.id_sg_funciones
  arn_clave_datos             = module.seguridad.arn_clave_datos
  directorio_paquetes         = "${path.root}/../../../workers/dist"
  arns_colas                  = module.mensajeria.arns_colas
  urls_colas                  = module.mensajeria.urls_colas
  arn_tabla_perfil_publico    = module.datos.arn_tabla_perfil_publico
  nombre_tabla_perfil_publico = module.datos.nombre_tabla_perfil_publico
  arn_secreto_bd              = module.datos.arn_secreto_bd
  direccion_rds               = module.datos.direccion_rds
  arns_identidades_ses        = module.mensajeria.arns_identidades_ses
  correo_remitente            = var.correo_remitente
  correo_por_cola             = var.correo_api == "cola"
  carga_masiva_habilitada     = var.carga_masiva_habilitada
  ocr_habilitado              = var.ocr_habilitado
  trazado_xray                = var.trazado_xray
  arn_bucket_evidencias       = module.datos.arn_bucket_evidencias
  nombre_bucket_evidencias    = module.datos.nombre_bucket_evidencias
  arn_secreto_pepper          = module.seguridad.arns_secretos_api["doc-hmac-pepper"]
}

module "observabilidad" {
  source = "../../modules/observabilidad"

  nombre_proyecto = local.prefijo

  etiquetas_comunes        = local.etiquetas
  arn_tema_alertas         = module.mensajeria.arn_tema_alertas
  sufijo_arn_alb           = module.computo.sufijo_arn_alb
  sufijo_arn_grupo_destino = module.computo.sufijo_arn_grupo_destino
  identificador_rds        = module.datos.identificador_rds
  nombres_colas            = module.mensajeria.nombres_colas
  nombres_colas_fallidos   = module.mensajeria.nombres_colas_fallidos
}

module "respaldo" {
  source = "../../modules/respaldo"

  nombre_limite_permisos = var.nombre_limite_permisos

  nombre_proyecto = local.prefijo

  forzar_borrado    = !local.proteger
  etiquetas_comunes = local.etiquetas
  arn_clave_datos   = module.seguridad.arn_clave_datos
  arns_recursos     = [module.datos.arn_rds]
}
