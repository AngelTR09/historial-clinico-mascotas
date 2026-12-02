provider "aws" {
  region              = var.region
  allowed_account_ids = length(var.ids_cuentas_permitidas) == 0 ? null : var.ids_cuentas_permitidas

  default_tags {
    tags = {
      Project = "hcm"
      Env     = "prod"
      Owner   = var.owner
    }
  }
}

# Solo para el Web ACL y el certificado de CloudFront, que AWS exige en us-east-1.
provider "aws" {
  alias               = "us_east_1"
  region              = "us-east-1"
  allowed_account_ids = length(var.ids_cuentas_permitidas) == 0 ? null : var.ids_cuentas_permitidas

  default_tags {
    tags = {
      Project = "hcm"
      Env     = "prod"
      Owner   = var.owner
    }
  }
}
