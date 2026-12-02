mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }

  mock_data "aws_region" {
    defaults = { name = "us-east-2" }
  }
}

run "un_trail_multirregion_cifrado_y_con_validacion" {
  command = plan

  assert {
    condition     = aws_cloudtrail.cuenta.is_multi_region_trail && aws_cloudtrail.cuenta.include_global_service_events && aws_cloudtrail.cuenta.enable_log_file_validation
    error_message = "El trail cubre todas las regiones y los servicios globales y permite comprobar que nadie alteró los archivos."
  }

  assert {
    condition     = aws_s3_bucket.registros.force_destroy == false && aws_s3_bucket_public_access_block.registros.restrict_public_buckets && aws_s3_bucket_versioning.registros.versioning_configuration[0].status == "Enabled"
    error_message = "El bucket de registros es privado, versionado y no se borra con contenido."
  }
}

run "rechaza_una_retencion_menor_a_90_dias" {
  command = plan

  variables {
    dias_retencion = 30
  }

  expect_failures = [var.dias_retencion]
}
