# GitHub Actions se conecta a AWS mediante OIDC, sin guardar claves de acceso permanentes.
# Se utilizan dos roles:
# - Plan: permite validar los cambios de los pull requests con terraform plan.
# - Despliegue: uno por entorno (dev, qa y prod). Solo puede asumirlo un job que utilice el GitHub
#   Environment de ese nombre, restringido a la rama main y, en qa y prod, con aprobación.
# El despliegue no utiliza AdministratorAccess. Sus permisos se definen en una política propia
# que limita los servicios, la región y los recursos de su entorno.

data "aws_caller_identity" "actual" {}

locals {
  # GitHub emite el `sub` con el identificador inmutable del repositorio cuando este lo tiene activado
  # (repo:<dueño>@<id>/<repo>@<id>): así un repositorio renombrado o recreado con el mismo nombre no hereda el
  # acceso. Se confía en UN solo prefijo: el que se pasa en prefijo_sub_github o, si va vacío, el clásico por nombre.
  prefijo_sub = var.prefijo_sub_github != "" ? var.prefijo_sub_github : "repo:${var.repositorio_github}"

  cuenta        = data.aws_caller_identity.actual.account_id
  arn_proveedor = "arn:aws:iam::${local.cuenta}:oidc-provider/token.actions.githubusercontent.com"

  # Las únicas políticas administradas de AWS que Terraform puede adjuntar a los roles del proyecto.
  politicas_adjuntables = [
    "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy",
    "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole",
    "arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole",
    "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForBackup",
    "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForRestores",
  ]

  # Prefijo de nombres de cada entorno, incluidos los que todavía no tienen rol (prod): hay que negarlos igual.
  prefijos = { for entorno in setunion(var.entornos_despliegue, ["dev", "qa", "prod"]) : entorno => lookup(var.prefijos_entornos, entorno, "${var.nombre_proyecto}-${entorno}") }

  # Lo propio de cada entorno: el prefijo de sus recursos (hcm-qa), su rol y el prefijo de su estado. El rol
  # de un entorno no nombra los recursos, los roles ni el estado de otro.
  entornos = { for entorno in var.entornos_despliegue : entorno => {
    prefijo = local.prefijos[entorno]
    rol     = "${var.prefijo_rol_despliegue}-${entorno}"
    estado  = "${var.raiz_estado}/${entorno}"
    roles   = "arn:aws:iam::${local.cuenta}:role/${local.prefijos[entorno]}-*"
    # Nombres que puede escribir en la zona compartida, incluidos los registros de validación de ACM (_xxx.).
    registros = entorno == var.entorno_raiz ? [var.dominio, "origen.${var.dominio}", "_*.${var.dominio}"] : ["${entorno}.${var.dominio}", "*.${entorno}.${var.dominio}"]
  } }

  # Nombres que el patrón "<prefijo>-*" de un entorno alcanza sin ser suyos: dev conserva "hcm", y "hcm-*" abarca
  # los de qa y prod y los roles con los que GitHub entra a AWS (hcm-github-*). Se niegan aparte.
  prefijos_ajenos = { for entorno, datos in local.entornos : entorno => sort([
    for otro in concat(values(local.prefijos), ["${var.nombre_proyecto}-github"]) : otro if startswith(otro, "${datos.prefijo}-")
  ]) }
}

resource "aws_iam_openid_connect_provider" "github" {
  count = var.crear_proveedor_oidc ? 1 : 0

  url             = "https://token.actions.githubusercontent.com"
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1", "1c58a3a8518e8759bf075b76b750d4f2df264fcd"]

  tags = var.etiquetas_comunes
}

# Rol de plan (pull requests)

resource "aws_iam_role" "plan" {
  name                 = "${var.nombre_proyecto}-github-plan"
  max_session_duration = 3600

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRoleWithWebIdentity"
      Principal = { Federated = local.arn_proveedor }
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = ["${local.prefijo_sub}:pull_request"]
        }
      }
    }]
  })

  tags = var.etiquetas_comunes
}

resource "aws_iam_role_policy_attachment" "plan_lectura" {
  role       = aws_iam_role.plan.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

# aws-iam-no-policy-wildcards: El comodín solo aparece en sentencias Deny (negar la lectura de secretos al rol de plan) y en el prefijo del estado; no concede nada fuera de ahí.
#tfsec:ignore:aws-iam-no-policy-wildcards
resource "aws_iam_role_policy" "plan_estado" {
  name = "estado-de-terraform"
  role = aws_iam_role.plan.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "ListarEstado"
        Effect    = "Allow"
        Action    = "s3:ListBucket"
        Resource  = var.arn_bucket_estado
        Condition = { StringLike = { "s3:prefix" = [var.raiz_estado, "${var.raiz_estado}/*"] } }
      },
      {
        Sid      = "LeerEstado"
        Effect   = "Allow"
        Action   = "s3:GetObject"
        Resource = "${var.arn_bucket_estado}/${var.raiz_estado}/*"
      },
      # use_lockfile bloquea el estado con un objeto <clave>.tflock dentro del mismo bucket: el plan
      # solo puede escribir y borrar esos archivos, nunca el estado ni otro objeto.
      {
        Sid      = "BloquearEstadoConArchivo"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
        Resource = "${var.arn_bucket_estado}/${var.raiz_estado}/*.tflock"
      },
      {
        Sid      = "DescifrarEstado"
        Effect   = "Allow"
        Action   = ["kms:Decrypt", "kms:DescribeKey", "kms:GenerateDataKey"]
        Resource = var.arn_clave_estado
      },
      # ReadOnlyAccess incluye s3:Get*: se niega la lectura de las evidencias y de los
      # secretos para que un pull_request nunca pueda leer datos de mascotas ni claves.
      {
        Sid      = "NoLeerEvidencias"
        Effect   = "Deny"
        Action   = "s3:GetObject"
        Resource = ["arn:aws:s3:::${var.nombre_proyecto}-evidencias-*/*", "arn:aws:s3:::${var.nombre_proyecto}-*-evidencias-*/*"]
      },
      {
        Sid      = "NoLeerValoresDeSecretos"
        Effect   = "Deny"
        Action   = "secretsmanager:GetSecretValue"
        Resource = "*"
      },
      # Terraform necesita leer los parámetros de configuración del proyecto (no secretos) para refrescar su estado;
      # cualquier otro parámetro de SSM sigue vedado.
      {
        Sid         = "NoLeerOtrosParametros"
        Effect      = "Deny"
        Action      = "ssm:GetParameter*"
        NotResource = ["arn:aws:ssm:*:${local.cuenta}:parameter/${var.nombre_proyecto}/*", "arn:aws:ssm:*:${local.cuenta}:parameter/${var.nombre_proyecto}-*/*"]
      },
    ]
  })
}

# Roles de despliegue (uno por entorno)

resource "aws_iam_role" "despliegue" {
  for_each = local.entornos

  name                 = each.value.rol
  max_session_duration = 3600

  # Un job que declara `environment: qa` recibe de GitHub el sub <prefijo>:environment:qa. Es el único que acepta
  # el rol de qa: sin comodines y sin el formato de rama (ref:refs/heads/...), que dejaría entrar a cualquier job de esa rama.
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRoleWithWebIdentity"
      Principal = { Federated = local.arn_proveedor }
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = "${local.prefijo_sub}:environment:${each.key}"
        }
      }
    }]
  })

  tags = var.etiquetas_comunes
}

# aws-iam-no-policy-wildcards: Las acciones terminan en :* por servicio porque Terraform crea, lee, actualiza y borra cada recurso del stack; el límite está en la región, en los ARN de los roles y buckets del proyecto y en el prefijo del estado.
#tfsec:ignore:aws-iam-no-policy-wildcards
resource "aws_iam_policy" "despliegue" {
  for_each = local.entornos
  #checkov:skip=CKV_AWS_289:Terraform crea roles IAM del proyecto; se limita a roles del proyecto y a cinco políticas administradas concretas
  #checkov:skip=CKV_AWS_290:Terraform escribe en los servicios del stack; el límite es la región, los ARN del proyecto y el prefijo del estado
  #checkov:skip=CKV_AWS_355:Crear recursos de red, balanceador o clave KMS no admite restringir por ARN; se limita por servicio y por región
  #checkov:skip=CKV_AWS_286:La escalada de privilegios de IAM se acota a roles hcm-* y a una lista cerrada de políticas administradas
  #checkov:skip=CKV_AWS_287:Sin permisos de credenciales de IAM: solo roles del proyecto
  #checkov:skip=CKV_AWS_288:Sin acceso a datos del estado fuera de su prefijo; las lecturas amplias son las de refresco de Terraform
  #checkov:skip=CKV_AWS_63:Las acciones usan comodín por servicio; el límite es la región, el ARN y el prefijo del estado
  name        = "${each.value.rol}-terraform"
  description = "Terraform del entorno ${each.key}: servicios del stack en una región, roles y buckets del proyecto, estado bajo su prefijo."

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [

      # El rol de despliegue puede leer y actualizar el estado de su entorno,
      # además de crear y eliminar su archivo de bloqueo.

      {
        Sid       = "ListarEstadoDelPrefijo"
        Effect    = "Allow"
        Action    = "s3:ListBucket"
        Resource  = var.arn_bucket_estado
        Condition = { StringLike = { "s3:prefix" = [each.value.estado, "${each.value.estado}/*"] } }
      },
      {
        Sid      = "LeerYEscribirElEstado"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = "${var.arn_bucket_estado}/${each.value.estado}/terraform.tfstate"
      },
      {
        Sid      = "CrearYBorrarElArchivoDeBloqueo"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
        Resource = "${var.arn_bucket_estado}/${each.value.estado}/terraform.tfstate.tflock"
      },
      {
        Sid      = "ClaveDelEstado"
        Effect   = "Allow"
        Action   = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey", "kms:DescribeKey"]
        Resource = var.arn_clave_estado
      },

      # Se permite administrar los buckets de la web y de evidencias del proyecto,
      # sin incluir el bucket utilizado para guardar el estado de Terraform.

      {
        Sid      = "BucketsDelProyecto"
        Effect   = "Allow"
        Action   = "s3:*"
        Resource = [for b in ["web", "evidencias"] : "arn:aws:s3:::${each.value.prefijo}-${b}-*"]
      },
      {
        Sid      = "ObjetosDeLosBucketsDelProyecto"
        Effect   = "Allow"
        Action   = "s3:*"
        Resource = [for b in ["web", "evidencias"] : "arn:aws:s3:::${each.value.prefijo}-${b}-*/*"]
      },
      # Los permisos de los servicios regionales se limitan a la región
      {
        Sid    = "ServiciosRegionalesDelStack"
        Effect = "Allow"
        Action = [
          "ec2:*", "ecs:*", "ecr:*", "elasticloadbalancing:*", "rds:*", "sqs:*", "sns:*", "lambda:*",
          "cognito-idp:*", "kms:*", "secretsmanager:*", "ssm:*", "logs:*", "cloudwatch:*", "events:*",
          "application-autoscaling:*", "backup:*", "backup-storage:*", "dynamodb:*", "ses:*", "acm:*",
        ]
        Resource  = "*"
        Condition = { StringEquals = { "aws:RequestedRegion" = var.region } }
      },
      # CloudFront solo acepta certificados y Web ACL creados en us-east-1: es la única excepción a la región.
      {
        Sid       = "CertificadoYWafDeCloudFront"
        Effect    = "Allow"
        Action    = ["acm:*", "wafv2:*"]
        Resource  = "*"
        Condition = { StringEquals = { "aws:RequestedRegion" = "us-east-1" } }
      },
      # CloudFront es un servicio global
      {
        Sid      = "CloudFront"
        Effect   = "Allow"
        Action   = "cloudfront:*"
        Resource = "*"
      },

      # Los permisos de IAM se aplican a los roles del proyecto.
      # Solo se pueden adjuntar o quitar las políticas administradas permitidas.

      {
        Sid    = "RolesDelProyecto"
        Effect = "Allow"
        Action = [
          "iam:CreateRole", "iam:DeleteRole", "iam:GetRole", "iam:UpdateRole", "iam:UpdateAssumeRolePolicy",
          "iam:TagRole", "iam:UntagRole", "iam:PutRolePolicy", "iam:GetRolePolicy", "iam:DeleteRolePolicy",
          "iam:ListRolePolicies", "iam:ListAttachedRolePolicies", "iam:ListInstanceProfilesForRole", "iam:ListRoleTags",
        ]
        Resource = each.value.roles
      },
      {
        Sid       = "AdjuntarSoloPoliticasPermitidas"
        Effect    = "Allow"
        Action    = ["iam:AttachRolePolicy", "iam:DetachRolePolicy"]
        Resource  = each.value.roles
        Condition = { ArnEquals = { "iam:PolicyARN" = local.politicas_adjuntables } }
      },
      {
        Sid       = "PasarRolesSoloAEcsLambdaYBackup"
        Effect    = "Allow"
        Action    = "iam:PassRole"
        Resource  = each.value.roles
        Condition = { StringEquals = { "iam:PassedToService" = ["ecs-tasks.amazonaws.com", "lambda.amazonaws.com", "backup.amazonaws.com"] } }
      },
      {
        Sid      = "RolesVinculadosAServicios"
        Effect   = "Allow"
        Action   = "iam:CreateServiceLinkedRole"
        Resource = "arn:aws:iam::${local.cuenta}:role/aws-service-role/*"
      },
      # Entornos aislados: los servicios regionales de arriba no se pueden acotar por nombre en todos
      # los casos, así que se niega todo lo que lleve la etiqueta Env de otro entorno (prod, por ejemplo).
      # Todos los recursos llevan Env por default_tags. `bootstrap` se exceptúa: es la clave del estado.
      {
        Sid      = "NoTocarOtroEntorno"
        Effect   = "Deny"
        Action   = "*"
        Resource = "*"
        Condition = {
          StringNotEquals = { "aws:ResourceTag/Env" = [each.key, "bootstrap"] }
          Null            = { "aws:ResourceTag/Env" = "false" }
        }
      },
    ]
  })
}

resource "aws_iam_role_policy_attachment" "despliegue" {
  for_each = local.entornos

  role       = aws_iam_role.despliegue[each.key].name
  policy_arn = aws_iam_policy.despliegue[each.key].arn
}

# El rol de dev existía antes de separar los entornos: se conserva en el estado en lugar de recrearlo.
moved {
  from = aws_iam_role.despliegue
  to   = aws_iam_role.despliegue["dev"]
}

moved {
  from = aws_iam_policy.despliegue
  to   = aws_iam_policy.despliegue["dev"]
}

moved {
  from = aws_iam_role_policy_attachment.despliegue
  to   = aws_iam_role_policy_attachment.despliegue["dev"]
}

# Lo que el patrón de nombres de un entorno alcanza sin ser suyo (solo ocurre con dev, que conserva "hcm"). Va en una
# política en línea aparte para no acercar la política principal al límite de 6144 caracteres.
resource "aws_iam_role_policy" "despliegue_nombres_ajenos" {
  for_each = { for entorno, ajenos in local.prefijos_ajenos : entorno => ajenos if length(ajenos) > 0 }

  name = "nombres-de-otros-entornos"
  role = aws_iam_role.despliegue[each.key].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid    = "NegarLosNombresAjenos"
      Effect = "Deny"
      Action = ["iam:*", "s3:*"]
      Resource = flatten([for p in each.value : [
        "arn:aws:iam::${local.cuenta}:role/${p}-*",
        "arn:aws:s3:::${p}-*",
        "arn:aws:s3:::${p}-*/*",
      ]])
    }]
  })
}

# Registros del dominio: cada entorno escribe solo sus nombres en la zona compartida. Route 53 es global.
resource "aws_iam_role_policy" "despliegue_dns" {
  # Depende del dominio, que se conoce al planear; el ARN de la zona no existe hasta aplicar.
  for_each = var.dominio == "" ? {} : local.entornos

  name = "registros-del-dominio"
  role = aws_iam_role.despliegue[each.key].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "LeerLaZona"
        Effect   = "Allow"
        Action   = ["route53:GetHostedZone", "route53:ListResourceRecordSets", "route53:ListTagsForResource"]
        Resource = var.arn_zona_dns
      },
      {
        Sid      = "EscribirSoloSusRegistros"
        Effect   = "Allow"
        Action   = "route53:ChangeResourceRecordSets"
        Resource = var.arn_zona_dns
        Condition = {
          "ForAllValues:StringLike" = { "route53:ChangeResourceRecordSetsNormalizedRecordNames" = each.value.registros }
          Null                      = { "route53:ChangeResourceRecordSetsNormalizedRecordNames" = "false" }
        }
      },
      {
        Sid      = "EsperarElCambio"
        Effect   = "Allow"
        Action   = "route53:GetChange"
        Resource = "arn:aws:route53:::change/*"
      },
    ]
  })
}
