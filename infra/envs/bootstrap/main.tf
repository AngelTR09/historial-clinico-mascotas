# Se aplica UNA vez, con estado local, antes que cualquier otro entorno. Después de
# aplicarlo se copia terraform.tfstate al bucket que él mismo crea (terraform init
# -migrate-state) y dev, qa y prod pasan a usar ese bucket como backend, cada uno con su clave.
# Ver README.md para el procedimiento completo.

provider "aws" {
  region              = var.region
  allowed_account_ids = length(var.ids_cuentas_permitidas) == 0 ? null : var.ids_cuentas_permitidas

  default_tags {
    tags = local.etiquetas
  }
}

locals {
  etiquetas = {
    Project = "hcm"
    Env     = "bootstrap"
    Owner   = var.owner
  }
}

module "estado" {
  source = "../../modules/bootstrap"

  nombre_proyecto   = var.nombre_proyecto
  etiquetas_comunes = local.etiquetas
}

module "presupuesto" {
  source = "../../modules/presupuesto"

  nombre_proyecto                 = var.nombre_proyecto
  correos_alerta                  = var.correos_alerta
  arn_monitor_anomalias_existente = var.arn_monitor_anomalias_existente
  etiquetas_comunes               = local.etiquetas
}

module "github_oidc" {
  source = "../../modules/github-oidc"

  nombre_proyecto      = var.nombre_proyecto
  repositorio_github   = var.repositorio_github
  prefijo_sub_github   = var.prefijo_sub_github
  crear_proveedor_oidc = var.crear_proveedor_oidc
  arn_bucket_estado    = module.estado.arn_bucket_estado
  arn_clave_estado     = module.estado.arn_clave_estado
  entornos_despliegue  = var.entornos_despliegue
  region               = var.region
  etiquetas_comunes    = local.etiquetas
}
