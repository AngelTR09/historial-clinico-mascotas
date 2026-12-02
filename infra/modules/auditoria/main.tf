# CloudTrail: quién hizo qué en la cuenta de AWS. Un solo trail para toda la cuenta (por eso lo crea el bootstrap y
# no cada entorno: la primera copia de los eventos de administración no cobra y las siguientes sí). Es
# multirregión para registrar también IAM, CloudFront y lo que el proyecto crea en us-east-1.
# Tiene su propia clave KMS: las claves de datos son de cada entorno y se destruyen con él.

data "aws_caller_identity" "actual" {}

data "aws_region" "actual" {}

locals {
  cuenta       = data.aws_caller_identity.actual.account_id
  nombre_trail = "${var.nombre_proyecto}-auditoria"
  arn_trail    = "arn:aws:cloudtrail:${data.aws_region.actual.name}:${local.cuenta}:trail/${local.nombre_trail}"
}

resource "aws_kms_key" "auditoria" {
  description             = "Cifra los registros de CloudTrail"
  enable_key_rotation     = true
  deletion_window_in_days = 30

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "HabilitarIAMDeLaCuenta"
        Effect    = "Allow"
        Principal = { AWS = "arn:aws:iam::${local.cuenta}:root" }
        Action    = "kms:*"
        Resource  = "*"
      },
      {
        Sid       = "CloudTrailCifraSusRegistros"
        Effect    = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action    = "kms:GenerateDataKey*"
        Resource  = "*"
        Condition = {
          StringEquals = { "aws:SourceArn" = local.arn_trail }
          StringLike   = { "kms:EncryptionContext:aws:cloudtrail:arn" = "arn:aws:cloudtrail:*:${local.cuenta}:trail/*" }
        }
      },
      {
        Sid       = "CloudTrailDescribeLaClave"
        Effect    = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action    = "kms:DescribeKey"
        Resource  = "*"
        Condition = { StringEquals = { "aws:SourceArn" = local.arn_trail } }
      },
    ]
  })

  tags = var.etiquetas_comunes
}

resource "aws_kms_alias" "auditoria" {
  name          = "alias/${local.nombre_trail}"
  target_key_id = aws_kms_key.auditoria.key_id
}

# aws-s3-enable-bucket-logging: es el destino de la auditoría de la cuenta; registrar sus propios accesos no agrega evidencia que CloudTrail no dé.
#tfsec:ignore:aws-s3-enable-bucket-logging
#tfsec:ignore:aws-cloudtrail-require-bucket-access-logging
resource "aws_s3_bucket" "registros" {
  #checkov:skip=CKV_AWS_18:Es el destino de la auditoria de la cuenta; sus accesos con credenciales quedan en el propio CloudTrail
  #checkov:skip=CKV_AWS_144:Sin replicacion entre regiones: ningun RNF la pide y duplica el almacenamiento
  #checkov:skip=CKV2_AWS_62:Sin notificaciones de eventos: ningun consumidor
  bucket        = "${local.nombre_trail}-${local.cuenta}"
  force_destroy = var.forzar_borrado

  tags = var.etiquetas_comunes
}

resource "aws_s3_bucket_versioning" "registros" {
  bucket = aws_s3_bucket.registros.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "registros" {
  bucket = aws_s3_bucket.registros.id

  rule {
    bucket_key_enabled = true

    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.auditoria.arn
    }
  }
}

resource "aws_s3_bucket_public_access_block" "registros" {
  bucket                  = aws_s3_bucket.registros.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "registros" {
  bucket = aws_s3_bucket.registros.id

  rule {
    id     = "expirar-registros"
    status = "Enabled"

    filter {}

    expiration {
      days = var.dias_retencion
    }

    noncurrent_version_expiration {
      noncurrent_days = 30
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  depends_on = [aws_s3_bucket_versioning.registros]
}

resource "aws_s3_bucket_policy" "registros" {
  bucket = aws_s3_bucket.registros.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "CloudTrailRevisaElBucket"
        Effect    = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action    = "s3:GetBucketAcl"
        Resource  = aws_s3_bucket.registros.arn
        Condition = { StringEquals = { "aws:SourceArn" = local.arn_trail } }
      },
      {
        Sid       = "CloudTrailEscribe"
        Effect    = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action    = "s3:PutObject"
        Resource  = "${aws_s3_bucket.registros.arn}/AWSLogs/${local.cuenta}/*"
        Condition = { StringEquals = { "aws:SourceArn" = local.arn_trail, "s3:x-amz-acl" = "bucket-owner-full-control" } }
      },
      {
        Sid       = "SoloConTLS"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [aws_s3_bucket.registros.arn, "${aws_s3_bucket.registros.arn}/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      },
    ]
  })

  depends_on = [aws_s3_bucket_public_access_block.registros]
}

# aws-cloudtrail-ensure-cloudwatch-integration: sin copia a CloudWatch Logs, que cobra por GB y no alimentaría ninguna alarma.
#tfsec:ignore:aws-cloudtrail-ensure-cloudwatch-integration
resource "aws_cloudtrail" "cuenta" {
  #checkov:skip=CKV_AWS_252:Sin aviso SNS por cada entrega: nadie lo consumiria
  #checkov:skip=CKV2_AWS_10:Sin copia a CloudWatch Logs: cobra por GB y no hay alarmas sobre estos eventos
  name                          = local.nombre_trail
  s3_bucket_name                = aws_s3_bucket.registros.id
  kms_key_id                    = aws_kms_key.auditoria.arn
  is_multi_region_trail         = true
  include_global_service_events = true
  enable_log_file_validation    = true

  tags = var.etiquetas_comunes

  depends_on = [aws_s3_bucket_policy.registros]
}
