# Corre sin credenciales ni cuenta AWS: `terraform test` con proveedor simulado.
mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }

  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::hcm-logs-datos-123456789012" }
  }
}

variables {
  proposito           = "datos"
  arns_buckets_origen = ["arn:aws:s3:::hcm-web-123456789012", "arn:aws:s3:::hcm-evidencias-123456789012"]
}

run "bucket_de_logs_privado_con_sse_s3_y_expiracion" {
  command = plan

  assert {
    condition     = aws_s3_bucket.logs.bucket == "hcm-logs-datos-123456789012"
    error_message = "El nombre lleva el prefijo del proyecto, el propósito y la cuenta."
  }

  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.logs.rule).apply_server_side_encryption_by_default).sse_algorithm == "AES256"
    error_message = "El destino de los logs debe usar SSE-S3: con SSE-KMS por defecto S3 no entrega los logs."
  }

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.logs.block_public_acls,
      aws_s3_bucket_public_access_block.logs.block_public_policy,
      aws_s3_bucket_public_access_block.logs.ignore_public_acls,
      aws_s3_bucket_public_access_block.logs.restrict_public_buckets,
    ])
    error_message = "El bucket de logs no puede tener ningún acceso público."
  }

  assert {
    condition     = one(aws_s3_bucket_lifecycle_configuration.logs.rule[0].expiration).days == 90
    error_message = "Los logs expiran a los 90 días por defecto."
  }
}

run "solo_el_servicio_de_logs_escribe_y_solo_por_los_buckets_origen" {
  # apply con proveedor simulado: el JSON de la política se conoce solo tras aplicar.
  command = apply

  assert {
    condition     = strcontains(aws_s3_bucket_policy.logs.policy, "logging.s3.amazonaws.com") && strcontains(aws_s3_bucket_policy.logs.policy, "arn:aws:s3:::hcm-evidencias-123456789012") && strcontains(aws_s3_bucket_policy.logs.policy, "aws:SourceAccount")
    error_message = "La política permite escribir solo al servicio de logs de S3, por los buckets origen y desde esta cuenta."
  }

  assert {
    condition     = strcontains(aws_s3_bucket_policy.logs.policy, "aws:SecureTransport")
    error_message = "Todo acceso al bucket de logs exige TLS."
  }
}

run "un_bucket_origen_con_comodin_se_rechaza" {
  command = plan

  variables {
    arns_buckets_origen = ["arn:aws:s3:::hcm-*"]
  }

  expect_failures = [var.arns_buckets_origen]
}

run "por_defecto_no_entra_el_alb_ni_la_vpc_y_no_hay_acl" {
  command = apply

  assert {
    condition     = !strcontains(aws_s3_bucket_policy.logs.policy, "EntregaDeLogsDelALB") && !strcontains(aws_s3_bucket_policy.logs.policy, "delivery.logs.amazonaws.com")
    error_message = "Sin encenderlo, ni el ALB ni los logs de flujo pueden escribir en el bucket."
  }

  assert {
    condition     = one(aws_s3_bucket_ownership_controls.logs.rule).object_ownership == "BucketOwnerEnforced" && length(aws_s3_bucket_acl.cloudfront) == 0
    error_message = "Sin CloudFront el bucket no tiene ACL."
  }
}

run "el_alb_y_la_vpc_escriben_solo_bajo_su_prefijo" {
  command = apply

  variables {
    registrar_alb = true
    registrar_vpc = true
  }

  assert {
    condition     = strcontains(aws_s3_bucket_policy.logs.policy, "/alb/AWSLogs/123456789012/*")
    error_message = "El ALB escribe solo bajo alb/ y en la carpeta de esta cuenta."
  }

  assert {
    condition     = strcontains(aws_s3_bucket_policy.logs.policy, "/vpc/AWSLogs/123456789012/*") && strcontains(aws_s3_bucket_policy.logs.policy, "bucket-owner-full-control")
    error_message = "Los logs de flujo escriben solo bajo vpc/ y dejando el objeto en manos del dueño del bucket."
  }
}

run "el_bucket_de_cloudfront_activa_la_acl_y_no_lleva_otros_origenes" {
  command = plan

  variables {
    proposito            = "borde"
    arns_buckets_origen  = []
    registrar_cloudfront = true
  }

  assert {
    condition     = one(aws_s3_bucket_ownership_controls.logs.rule).object_ownership == "BucketOwnerPreferred" && length(aws_s3_bucket_acl.cloudfront) == 1
    error_message = "CloudFront escribe con una ACL: el bucket que lo recibe la necesita activa."
  }
}

run "cloudfront_mezclado_con_otros_origenes_se_rechaza" {
  command = plan

  variables {
    registrar_cloudfront = true
  }

  expect_failures = [aws_s3_bucket_acl.cloudfront]
}

run "menos_de_30_dias_de_retencion_se_rechaza" {
  command = plan

  variables {
    dias_retencion = 7
  }

  expect_failures = [var.dias_retencion]
}
