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

  arns_roles_despliegue = sort([for e in local.entornos : "arn:aws:iam::${local.cuenta}:role/${e.rol}"])
  arn_limite_permisos   = "arn:aws:iam::${local.cuenta}:policy/${var.nombre_proyecto}-limite-permisos"

  # Buckets que administra el Terraform del entorno. `logs-datos` recibe los logs de acceso de los otros dos y del ALB;
  # `logs-borde`, el registro de CloudFront. El de logs del estado (`logs-tfstate`) es del bootstrap y queda fuera, como
  # el de estado.
  buckets_del_proyecto = ["web", "evidencias", "logs-datos", "logs-borde"]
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
      # Esos parámetros son SecureString (OCR_ENABLED), y para leerlos el plan debe descifrarlos con la clave de datos del
      # entorno. Esa clave la crea cada entorno, no el bootstrap, así que no se puede nombrar aquí: se permite descifrar solo
      # cuando la llamada la hace Systems Manager (kms:ViaService). Con eso el rol no puede usar la clave para nada más, y
      # NoLeerOtrosParametros sigue limitando qué parámetros alcanza.
      {
        Sid       = "DescifrarParametrosDelProyecto"
        Effect    = "Allow"
        Action    = "kms:Decrypt"
        Resource  = "arn:aws:kms:${var.region}:${local.cuenta}:key/*"
        Condition = { StringEquals = { "kms:ViaService" = "ssm.${var.region}.amazonaws.com" } }
      },
    ]
  })
}

# Límite de permisos de los roles del proyecto

# Tope de lo que puede llegar a hacer CUALQUIER rol que cree el despliegue (los de la API, las Lambdas
# y AWS Backup). Un límite de permisos no concede nada: el permiso efectivo de un rol es lo que su
# propia política permite Y este límite también permite.
#
# Cierra la escalada de privilegios del rol de despliegue: como puede crear roles de su prefijo, escribirles
# políticas en línea y pasarlos a Lambda o ECS, sin este tope podía fabricar un rol con cualquier
# permiso y ejecutar código con él. Ahora solo puede crear roles que lleven este límite, y el límite
# no incluye IAM, STS ni ningún servicio ajeno al stack.
#
# Los comodines por servicio son deliberados: aquí no otorgan (lo que otorga es la política de cada
# rol, que nombra su cola, su tabla o su secreto), solo marcan hasta dónde podría llegar una política.
# aws-iam-no-policy-wildcards: Es un límite de permisos (tope), no una concesión; los comodines por servicio no otorgan acceso por sí mismos.
#tfsec:ignore:aws-iam-no-policy-wildcards
resource "aws_iam_policy" "limite_permisos" {
  count = var.usar_limite_permisos ? 1 : 0

  name        = "${var.nombre_proyecto}-limite-permisos"
  description = "Tope de los roles del proyecto: servicios del stack en una región, sin IAM ni STS."

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid    = "ServiciosQueUsanLosRolesDelProyecto"
      Effect = "Allow"
      Action = [
        # API y Lambdas
        "logs:*", "sqs:*", "dynamodb:*", "s3:*", "ses:*", "sns:Publish", "kms:*", "cloudwatch:PutMetricData",
        "secretsmanager:GetSecretValue", "ssm:GetParameter*",
        # La tarea de ECS descarga su imagen
        "ecr:GetAuthorizationToken", "ecr:BatchGetImage", "ecr:BatchCheckLayerAvailability", "ecr:GetDownloadUrlForLayer",
        # Las Lambdas dentro de la VPC crean su interfaz de red
        "ec2:CreateNetworkInterface", "ec2:DeleteNetworkInterface", "ec2:AssignPrivateIpAddresses", "ec2:UnassignPrivateIpAddresses", "ec2:Describe*",
        # AWS Backup respalda y restaura la base
        "rds:*", "backup:*", "backup-storage:*", "tag:GetResources",
        # La Lambda de OCR (segundo incremento)
        "textract:DetectDocumentText",
        # La API pone a cada usuario en el grupo de su rol (autenticacion = "cognito")
        "cognito-idp:AdminAddUserToGroup",
        # Trazado de X-Ray en las Lambdas (trazado_xray) y en la API (trazado_api)
        "xray:PutTraceSegments", "xray:PutTelemetryRecords",
      ]
      Resource  = "*"
      Condition = { StringEquals = { "aws:RequestedRegion" = var.region } }
    }]
  })

  tags = var.etiquetas_comunes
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
    Statement = concat([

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
        Resource = [for b in local.buckets_del_proyecto : "arn:aws:s3:::${each.value.prefijo}-${b}-*"]
      },
      {
        Sid      = "ObjetosDeLosBucketsDelProyecto"
        Effect   = "Allow"
        Action   = "s3:*"
        Resource = [for b in local.buckets_del_proyecto : "arn:aws:s3:::${each.value.prefijo}-${b}-*/*"]
      },
      # El módulo logs-acceso lee el identificador canónico de la cuenta (aws_canonical_user_id) para la ACL del bucket de
      # CloudFront, y eso usa ListAllMyBuckets. La acción no admite un recurso concreto: solo lista los nombres de los buckets.
      {
        Sid      = "LeerElIdCanonicoDeLaCuenta"
        Effect   = "Allow"
        Action   = "s3:ListAllMyBuckets"
        Resource = "*" # NOSONAR ListAllMyBuckets no admite restringir por recurso; solo lista nombres de buckets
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
      ],
      # Sin límite de permisos (usar_limite_permisos = false).
      [for sentencia in [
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
      ] : sentencia if !var.usar_limite_permisos],
      # Con límite: solo se crean o escriben roles que lo lleven.
      [for sentencia in [
        {
          Sid    = "LeerYBorrarRolesDelProyecto"
          Effect = "Allow"
          Action = [
            "iam:GetRole", "iam:DeleteRole", "iam:UpdateRole", "iam:UpdateAssumeRolePolicy", "iam:TagRole", "iam:UntagRole",
            "iam:GetRolePolicy", "iam:ListRolePolicies", "iam:ListAttachedRolePolicies", "iam:ListInstanceProfilesForRole", "iam:ListRoleTags",
          ]
          Resource = each.value.roles
        },
        # Crear un rol o cambiarle una política en línea solo se permite si el rol lleva el límite de permisos.
        {
          Sid       = "EscribirRolesSoloConElLimite"
          Effect    = "Allow"
          Action    = ["iam:CreateRole", "iam:PutRolePolicy", "iam:DeleteRolePolicy", "iam:PutRolePermissionsBoundary"]
          Resource  = each.value.roles
          Condition = { StringEquals = { "iam:PermissionsBoundary" = local.arn_limite_permisos } }
        },
        {
          Sid      = "AdjuntarSoloPoliticasPermitidas"
          Effect   = "Allow"
          Action   = ["iam:AttachRolePolicy", "iam:DetachRolePolicy"]
          Resource = each.value.roles
          Condition = {
            ArnEquals    = { "iam:PolicyARN" = local.politicas_adjuntables }
            StringEquals = { "iam:PermissionsBoundary" = local.arn_limite_permisos }
          }
        },
        # Nadie le quita el límite a un rol del proyecto.
        {
          Sid      = "NoQuitarElLimite"
          Effect   = "Deny"
          Action   = "iam:DeleteRolePermissionsBoundary"
          Resource = "*"
        },
        # Los roles con los que GitHub entra a AWS quedan fuera de su prefijo, y además se niega
        # explícitamente: ningún despliegue puede cambiarse a sí mismo, a otro entorno ni al rol de plan. Solo se modifican desde el bootstrap, a mano.
        {
          Sid      = "NoTocarLosRolesDeGitHub"
          Effect   = "Deny"
          Action   = "iam:*"
          Resource = concat(["arn:aws:iam::${local.cuenta}:role/${var.nombre_proyecto}-github-*"], local.arns_roles_despliegue)
        },
      ] : sentencia if var.usar_limite_permisos],
      [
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
    ])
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
