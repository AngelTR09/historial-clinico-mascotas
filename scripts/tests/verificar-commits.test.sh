#!/usr/bin/env bash
# Prueba verificar-commits.sh en un repositorio desechable: no toca el del proyecto.
set -uo pipefail

guion="$(cd "$(dirname "$0")/.." && pwd)/verificar-commits.sh"
repo="$(mktemp -d)"
trap 'rm -rf "$repo"' EXIT
cd "$repo" || exit 1
git init -q
git config user.email prueba@example.com
git config user.name prueba
git config commit.gpgsign false
git config core.hooksPath /dev/null
git commit -q --allow-empty -m "chore: base"
base=$(git rev-parse HEAD)
fallos=0

# caso <nombre> <esperado: pasa|falla> <rama> <mensaje>
caso() {
  git reset -q --hard "$base"
  git commit -q --allow-empty -m "$4"
  local resultado=pasa
  RAMA="$3" bash "$guion" "$base..HEAD" > /dev/null 2>&1 || resultado=falla
  if [[ "$resultado" == "$2" ]]; then
    echo "ok     $1"
  else
    echo "FALLA  $1 (esperado: $2, resultado: $resultado)"
    fallos=$((fallos + 1))
  fi
}

caso "commit con scope" pasa "feat/ocr" "feat(infra): add isolated qa environment"
caso "commit sin scope y rama infra" pasa "infra/env-qa" "fix: validate cognito issuer"
caso "cuerpo en castellano" pasa "docs/flujo" "$(printf 'docs(docs): describe the flow\n\nPor qué se hace.\n\nRefs: RNF03')"
caso "sin tipo" falla "feat/x" "algunas modificaciones"
caso "tipo desconocido" falla "feat/x" "infra(red): add endpoint"
caso "descripción en mayúscula" falla "feat/x" "feat(api): Add endpoint"
caso "punto final" falla "feat/x" "feat(api): add endpoint."
caso "agente de IA como coautor" falla "feat/x" "$(printf 'feat(api): add endpoint\n\nCo-authored-by: Copilot <copilot@example.com>')"
caso "coautor humano permitido" pasa "feat/x" "$(printf 'feat(api): add endpoint\n\nCo-authored-by: Persona <persona@example.com>')"
caso "rama sin tipo" falla "mi-rama" "feat(api): add endpoint"
caso "rama development" falla "development" "feat(api): add endpoint"

if ((fallos == 0)); then echo "todas las pruebas pasan"; else echo "$fallos prueba(s) fallan"; fi
exit "$fallos"
