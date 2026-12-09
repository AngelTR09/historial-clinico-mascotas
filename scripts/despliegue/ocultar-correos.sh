#!/usr/bin/env bash
# Ejecuta un comando y reemplaza por <correo> cualquier dirección de correo que imprima. El repositorio es público y
# Terraform muestra los correos en direcciones de recursos y en valores, también los que ya están en el estado. GitHub
# oculta por su parte los secretos, pero no un correo anterior que siga en el estado.
# Devuelve el código de salida del comando y mantiene separadas la salida normal y la de errores.
#   ocultar-correos.sh <comando> [argumentos...]
set -o pipefail
if [[ "$#" -eq 0 ]]; then
  echo "Uso: ocultar-correos.sh <comando> [argumentos...]" >&2
  exit 64
fi

filtrar() { sed -u -E "s/[A-Za-z0-9._%+'-]+@([A-Za-z0-9-]+\.)+[A-Za-z]{2,}/<correo>/g"; }

{ "$@" 2>&1 1>&3 3>&- | filtrar >&2 3>&-; } 3>&1 | filtrar
