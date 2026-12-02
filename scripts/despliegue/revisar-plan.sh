#!/usr/bin/env bash
# Detiene el despliegue si el plan:
#   1. destruye, reemplaza o deja de gestionar un recurso que guarda datos o del que depende recuperarlos o llegar
#      a ellos (base, buckets, tablas, claves, secretos, usuarios, colas, logs, respaldos, zona, red, y la
#      distribución de CloudFront, cuyo dominio va impreso en los QR); o
#   2. le quita a uno de ellos, sin reemplazarlo, una protección: borrado, respaldos o versionado.
# Un cambio así, cuando es intencional, se hace a mano, con respaldo y aprobación, nunca desde aquí.
# No es una revisión completa: no ve cambios que borren datos por otra vía (por ejemplo, una regla de ciclo de vida
# que caduque objetos). El plan lo sigue leyendo una persona.
#   revisar-plan.sh <plan.json>      (la salida de `terraform show -json <plan>`)
set -euo pipefail

plan="${1:?Uso: revisar-plan.sh <plan.json>}"
protegidos='["aws_db_instance","aws_s3_bucket","aws_s3_bucket_versioning","aws_dynamodb_table","aws_kms_key",
  "aws_secretsmanager_secret","aws_secretsmanager_secret_version","aws_cognito_user_pool","aws_cognito_user_group",
  "aws_sqs_queue","aws_ecr_repository","aws_cloudwatch_log_group","aws_backup_vault","aws_backup_plan",
  "aws_backup_selection","aws_cloudfront_distribution","aws_route53_zone","aws_vpc","aws_subnet"]'

# Ante un archivo que no es un plan se detiene: no revisar nunca equivale a aprobar.
if ! jq -e '.format_version' "$plan" > /dev/null 2>&1; then
  echo "no se pudo leer un plan de Terraform en $plan" >&2
  exit 1
fi

hallazgos=$(jq -r --argjson protegidos "$protegidos" '
  # Cada regla: [tipo, motivo, condición sobre {a: antes, d: después}].
  def debilita:
    .type as $t | .change.before as $a | .change.after as $d
    | [
        (select($t == "aws_db_instance") |
          (select($a.deletion_protection == true and $d.deletion_protection == false) | "quita deletion_protection"),
          (select($a.skip_final_snapshot == false and $d.skip_final_snapshot == true) | "deja de crear el snapshot final"),
          (select(($d.backup_retention_period | type) == "number" and $d.backup_retention_period < ($a.backup_retention_period // 0)) | "reduce los días de respaldo"),
          (select($a.identifier != null and $d.identifier != null and $a.identifier != $d.identifier) | "cambia el identificador de la base")),
        (select($t == "aws_cognito_user_pool") |
          select($a.deletion_protection == "ACTIVE" and $d.deletion_protection == "INACTIVE") | "quita deletion_protection"),
        (select($t == "aws_dynamodb_table") |
          (select($a.deletion_protection_enabled == true and $d.deletion_protection_enabled == false) | "quita deletion_protection"),
          (select($a.point_in_time_recovery[0].enabled == true and $d.point_in_time_recovery[0].enabled != true) | "apaga la recuperación a un punto en el tiempo")),
        (select($t == "aws_s3_bucket_versioning") |
          select($a.versioning_configuration[0].status == "Enabled" and $d.versioning_configuration[0].status != "Enabled") | "suspende el versionado"),
        (select($t == "aws_s3_bucket" or $t == "aws_backup_vault") |
          select($a.force_destroy == false and $d.force_destroy == true) | "permite borrarlo con contenido"),
        (select($t == "aws_ecr_repository") |
          select($a.force_delete == false and $d.force_delete == true) | "permite borrarlo con contenido"),
        (select($t == "aws_kms_key") |
          select($a.is_enabled == true and $d.is_enabled == false) | "deshabilita la clave")
      ] | .[];

  (.resource_changes // [])[]
  | . as $r
  | if (.change.actions | (index("delete") != null) or (index("forget") != null)) then
      [(if ($protegidos | index($r.type)) != null then "BLOQUEA" else "aviso" end), (.change.actions | join("+")), .address]
    elif .change.actions == ["update"] then
      debilita as $motivo | ["BLOQUEA", "update: " + $motivo, $r.address]
    else empty end
  | @tsv' "$plan")

if [[ -z "$hallazgos" ]]; then
  echo "el plan no destruye ni reemplaza ningún recurso, ni quita protecciones"
  exit 0
fi
echo "cambios del plan que destruyen, reemplazan, dejan de gestionar o desprotegen recursos:"
echo "$hallazgos"
if grep -q "^BLOQUEA" <<< "$hallazgos"; then
  echo "se detiene: el plan afecta recursos con datos (docs/migracion-dev.md, apartado Si el plan destruye algo)" >&2
  exit 1
fi
echo "ninguno guarda datos: el plan puede continuar"
