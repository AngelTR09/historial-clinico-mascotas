#!/usr/bin/env bash
# Sube el código nuevo de las Lambdas desplegadas. FUNCIONES (separadas por espacio) sale de la salida
# funciones_lambda de Terraform, porque las opcionales solo existen si el entorno las habilita; sin ella se
# actualizan las cuatro de siempre. En Terraform las funciones ignoran los cambios de su paquete
# (filename y source_code_hash): crearlas es cosa de `terraform apply`, actualizarlas es de este paso.
set -euo pipefail

region="${AWS_REGION:?Falta AWS_REGION}"
prefijo="${PREFIJO_FUNCIONES:-hcm}"
directorio="${DIRECTORIO_PAQUETES:-workers/dist}"

funciones="${FUNCIONES:-proyector normalizador recordatorios notificador}"

for f in $funciones; do
  aws lambda update-function-code --region "$region" --function-name "$prefijo-$f" \
    --zip-file "fileb://$directorio/$f.zip" --query LastModified --output text > /dev/null
  aws lambda wait function-updated --region "$region" --function-name "$prefijo-$f"
  echo "código actualizado: $prefijo-$f"
done
