# VPC de dos zonas SIN NAT Gateway (política de costos del proyecto). El ALB va en las subredes públicas; RDS y
# las Lambdas que leen la base, en las privadas. Las tareas de la API van en las privadas, sin IP pública, cuando
# api_privada = true (entonces llegan a AWS por endpoints) y en las públicas cuando es false. Los endpoints
# gateway de S3 y DynamoDB no cobran por hora.

data "aws_region" "actual" {}

locals {
  # Por defecto las dos primeras zonas de la región (a y b): la región cambia (us-east-1, us-east-2) y las
  # zonas escritas a mano rompían la red al cambiarla.
  zonas = length(var.zonas) > 0 ? var.zonas : ["${data.aws_region.actual.name}a", "${data.aws_region.actual.name}b"]
}

data "aws_ec2_managed_prefix_list" "cloudfront" {
  name = "com.amazonaws.global.cloudfront.origin-facing"
}

locals {
  # Una tarea Fargate privada baja su imagen de ECR (las capas salen de S3, por el endpoint gateway) y escribe en
  # CloudWatch Logs; SQS y Secrets Manager ya están en la lista base.
  endpoints_de_la_api = var.api_privada ? setunion(
    ["ecr.api", "ecr.dkr", "logs", "secretsmanager", "sqs"],
    compact([
      var.servicio_endpoint_correo,
      var.endpoint_cognito ? "cognito-idp" : "",
      var.endpoint_xray ? "xray" : "",
      var.endpoint_parametros ? "ssm" : "",
    ]),
  ) : toset([])
  endpoints = setunion(var.endpoints_interfaz, local.endpoints_de_la_api, var.endpoint_textract ? ["textract"] : [])
}

locals {
  cidr_publicas = [for i, _ in local.zonas : cidrsubnet(var.cidr_vpc, 8, i)]
  cidr_privadas = [for i, _ in local.zonas : cidrsubnet(var.cidr_vpc, 8, i + 10)]
}

# aws-ec2-require-vpc-flow-logs-for-all-vpcs: Flow logs diferidos: no los exige ningún RNF del PDF y suman costo de ingesta (alcance del PMV).
#tfsec:ignore:aws-ec2-require-vpc-flow-logs-for-all-vpcs
resource "aws_vpc" "principal" {
  #checkov:skip=CKV2_AWS_11:Flow logs diferidos: no los exige ningun RNF del PDF y suman costo de ingesta
  cidr_block           = var.cidr_vpc
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = merge(var.etiquetas_comunes, { Name = "${var.nombre_proyecto}-vpc" })
}

# La SG por defecto se deja sin reglas: nada la usa por accidente.
resource "aws_default_security_group" "predeterminado" {
  vpc_id = aws_vpc.principal.id

  tags = merge(var.etiquetas_comunes, { Name = "${var.nombre_proyecto}-sg-por-defecto-sin-reglas" })
}

resource "aws_internet_gateway" "principal" {
  vpc_id = aws_vpc.principal.id

  tags = merge(var.etiquetas_comunes, { Name = "${var.nombre_proyecto}-igw" })
}

resource "aws_subnet" "publica" {
  count = length(local.zonas)

  vpc_id                  = aws_vpc.principal.id
  availability_zone       = local.zonas[count.index]
  cidr_block              = local.cidr_publicas[count.index]
  map_public_ip_on_launch = false

  tags = merge(var.etiquetas_comunes, { Name = "${var.nombre_proyecto}-publica-${count.index}" })
}

resource "aws_subnet" "privada" {
  count = length(local.zonas)

  vpc_id            = aws_vpc.principal.id
  availability_zone = local.zonas[count.index]
  cidr_block        = local.cidr_privadas[count.index]

  tags = merge(var.etiquetas_comunes, { Name = "${var.nombre_proyecto}-privada-${count.index}" })
}

resource "aws_route_table" "publica" {
  vpc_id = aws_vpc.principal.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.principal.id
  }

  tags = merge(var.etiquetas_comunes, { Name = "${var.nombre_proyecto}-rt-publica" })
}

resource "aws_route_table" "privada" {
  vpc_id = aws_vpc.principal.id

  tags = merge(var.etiquetas_comunes, { Name = "${var.nombre_proyecto}-rt-privada" })
}

resource "aws_route_table_association" "publica" {
  count = length(local.zonas)

  subnet_id      = aws_subnet.publica[count.index].id
  route_table_id = aws_route_table.publica.id
}

resource "aws_route_table_association" "privada" {
  count = length(local.zonas)

  subnet_id      = aws_subnet.privada[count.index].id
  route_table_id = aws_route_table.privada.id
}

resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.principal.id
  service_name      = "com.amazonaws.${data.aws_region.actual.name}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.publica.id, aws_route_table.privada.id]

  tags = merge(var.etiquetas_comunes, { Name = "${var.nombre_proyecto}-vpce-s3" })
}

resource "aws_vpc_endpoint" "dynamodb" {
  vpc_id            = aws_vpc.principal.id
  service_name      = "com.amazonaws.${data.aws_region.actual.name}.dynamodb"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.publica.id, aws_route_table.privada.id]

  tags = merge(var.etiquetas_comunes, { Name = "${var.nombre_proyecto}-vpce-dynamodb" })
}

resource "aws_vpc_endpoint" "interfaz" {
  for_each = local.endpoints

  vpc_id              = aws_vpc.principal.id
  service_name        = "com.amazonaws.${data.aws_region.actual.name}.${each.key}"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = aws_subnet.privada[*].id
  security_group_ids  = [aws_security_group.endpoints.id]
  private_dns_enabled = true

  tags = merge(var.etiquetas_comunes, { Name = "${var.nombre_proyecto}-vpce-${each.key}" })
}

# Grupos de seguridad
# El tráfico sigue la ruta CloudFront -> ALB -> API -> RDS.
# Las Lambdas también pueden conectarse a RDS y a los endpoints de la VPC.

resource "aws_security_group" "alb" {
  #checkov:skip=CKV2_AWS_5:Se adjunta en el modulo computo mediante la salida id_sg_alb
  name        = "${var.nombre_proyecto}-alb"
  description = "ALB: solo recibe trafico de CloudFront"
  vpc_id      = aws_vpc.principal.id

  tags = merge(var.etiquetas_comunes, { Name = "${var.nombre_proyecto}-sg-alb" })
}

resource "aws_security_group" "api" {
  #checkov:skip=CKV2_AWS_5:Se adjunta en el modulo computo mediante la salida id_sg_api
  name        = "${var.nombre_proyecto}-api"
  description = "Tareas Fargate de la API"
  vpc_id      = aws_vpc.principal.id

  tags = merge(var.etiquetas_comunes, { Name = "${var.nombre_proyecto}-sg-api" })
}

resource "aws_security_group" "db" {
  #checkov:skip=CKV2_AWS_5:Se adjunta en el modulo datos mediante la salida id_sg_db
  name        = "${var.nombre_proyecto}-db"
  description = "RDS PostgreSQL: solo la API y las Lambdas"
  vpc_id      = aws_vpc.principal.id

  tags = merge(var.etiquetas_comunes, { Name = "${var.nombre_proyecto}-sg-db" })
}

resource "aws_security_group" "funciones" {
  #checkov:skip=CKV2_AWS_5:Se adjunta en el modulo trabajadores mediante la salida id_sg_funciones
  name        = "${var.nombre_proyecto}-funciones"
  description = "Lambdas dentro de la VPC"
  vpc_id      = aws_vpc.principal.id

  tags = merge(var.etiquetas_comunes, { Name = "${var.nombre_proyecto}-sg-funciones" })
}

resource "aws_security_group" "endpoints" {
  name        = "${var.nombre_proyecto}-endpoints"
  description = "Endpoints de interfaz de la VPC"
  vpc_id      = aws_vpc.principal.id

  tags = merge(var.etiquetas_comunes, { Name = "${var.nombre_proyecto}-sg-endpoints" })
}

# Regla suelta (aws_security_group_rule) y no aws_vpc_security_group_ingress_rule: Checkov solo reconoce la lista de
# prefijos de CloudFront en el primer tipo y, con el segundo, la marca como si abriera el puerto 80 a todo internet.
resource "aws_security_group_rule" "alb_desde_cloudfront" {
  type              = "ingress"
  security_group_id = aws_security_group.alb.id
  description       = var.alb_https ? "HTTPS desde los origenes de CloudFront" : "HTTP desde los origenes de CloudFront (TLS termina en CloudFront)"
  protocol          = "tcp"
  from_port         = var.alb_https ? 443 : 80
  to_port           = var.alb_https ? 443 : 80
  prefix_list_ids   = [data.aws_ec2_managed_prefix_list.cloudfront.id]
}

resource "aws_vpc_security_group_egress_rule" "alb_hacia_api" {
  security_group_id            = aws_security_group.alb.id
  description                  = "Hacia las tareas de la API"
  ip_protocol                  = "tcp"
  from_port                    = 3000
  to_port                      = 3000
  referenced_security_group_id = aws_security_group.api.id
}

resource "aws_vpc_security_group_ingress_rule" "api_desde_alb" {
  security_group_id            = aws_security_group.api.id
  description                  = "Trafico del ALB"
  ip_protocol                  = "tcp"
  from_port                    = 3000
  to_port                      = 3000
  referenced_security_group_id = aws_security_group.alb.id
}

# Con la API pública sus llamadas a AWS salen por internet (no hay NAT). Con la API privada esta regla no existe:
# solo puede salir hacia los endpoints, S3, DynamoDB y RDS.
resource "aws_vpc_security_group_egress_rule" "api_https" {
  count = var.api_privada ? 0 : 1

  security_group_id = aws_security_group.api.id
  description       = "APIs de AWS (S3, DynamoDB, SQS, ECR, Secrets Manager) por internet: sin NAT"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_egress_rule" "api_hacia_endpoints" {
  count = var.api_privada ? 1 : 0

  security_group_id            = aws_security_group.api.id
  description                  = "Endpoints de interfaz"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  referenced_security_group_id = aws_security_group.endpoints.id
}

resource "aws_vpc_security_group_egress_rule" "api_hacia_s3" {
  count = var.api_privada ? 1 : 0

  security_group_id = aws_security_group.api.id
  description       = "Endpoint gateway de S3 (evidencias y capas de la imagen)"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  prefix_list_id    = aws_vpc_endpoint.s3.prefix_list_id
}

resource "aws_vpc_security_group_egress_rule" "api_hacia_dynamodb" {
  count = var.api_privada ? 1 : 0

  security_group_id = aws_security_group.api.id
  description       = "Endpoint gateway de DynamoDB"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  prefix_list_id    = aws_vpc_endpoint.dynamodb.prefix_list_id
}

resource "aws_vpc_security_group_egress_rule" "api_hacia_db" {
  security_group_id            = aws_security_group.api.id
  description                  = "PostgreSQL"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.db.id
}

resource "aws_vpc_security_group_ingress_rule" "db_desde_api" {
  security_group_id            = aws_security_group.db.id
  description                  = "PostgreSQL desde la API"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.api.id
}

resource "aws_vpc_security_group_ingress_rule" "db_desde_funciones" {
  security_group_id            = aws_security_group.db.id
  description                  = "PostgreSQL desde las Lambdas"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.funciones.id
}

resource "aws_vpc_security_group_egress_rule" "funciones_hacia_db" {
  security_group_id            = aws_security_group.funciones.id
  description                  = "PostgreSQL"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.db.id
}

resource "aws_vpc_security_group_egress_rule" "funciones_hacia_endpoints" {
  security_group_id            = aws_security_group.funciones.id
  description                  = "Endpoints de interfaz"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  referenced_security_group_id = aws_security_group.endpoints.id
}

resource "aws_vpc_security_group_egress_rule" "funciones_hacia_s3" {
  security_group_id = aws_security_group.funciones.id
  description       = "Endpoint gateway de S3"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  prefix_list_id    = aws_vpc_endpoint.s3.prefix_list_id
}

resource "aws_vpc_security_group_egress_rule" "funciones_hacia_dynamodb" {
  security_group_id = aws_security_group.funciones.id
  description       = "Endpoint gateway de DynamoDB"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  prefix_list_id    = aws_vpc_endpoint.dynamodb.prefix_list_id
}

resource "aws_vpc_security_group_ingress_rule" "endpoints_desde_funciones" {
  security_group_id            = aws_security_group.endpoints.id
  description                  = "HTTPS desde las Lambdas"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  referenced_security_group_id = aws_security_group.funciones.id
}

# Con private_dns_enabled los nombres de Secrets Manager y SQS resuelven a estos endpoints para TODA la VPC,
# también para la API cuando tiene IP pública: sin esta regla sus conexiones a esos servicios caducaban y la
# tarea no arrancaba (ResourceInitializationError al leer los secretos).
resource "aws_vpc_security_group_ingress_rule" "endpoints_desde_api" {
  security_group_id            = aws_security_group.endpoints.id
  description                  = "HTTPS desde la API"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  referenced_security_group_id = aws_security_group.api.id
}
