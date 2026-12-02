#!/usr/bin/env bash
# Comprueba, antes de desplegar, cómo están protegidos los GitHub Environments dados:
#   todos     solo se despliega desde `main` (Deployment branches: Selected branches, con `main` y nada más)
#   qa, prod  además exigen aprobación humana
#   prod      además, quien lanza el despliegue no puede aprobarlo
# GitHub crea un environment sin ninguna protección la primera vez que un workflow lo nombra: sin esta
# comprobación, un repositorio sin configurar promovería a prod sin que nadie apruebe, y un workflow de otra rama
# podría desplegar sobre dev.
#   verificar-proteccion.sh dev qa prod
set -euo pipefail

repositorio="${GITHUB_REPOSITORY:?Falta GITHUB_REPOSITORY (dueño/nombre)}"
(($# > 0)) || { echo "Uso: verificar-proteccion.sh <environment>..." >&2; exit 1; }

fallos=0
for entorno in "$@"; do
  if ! datos=$(gh api "repos/$repositorio/environments/$entorno"); then
    echo "$entorno: no existe o no se puede leer" >&2
    fallos=1
    continue
  fi
  problemas=()

  if [[ $(jq -r '.deployment_branch_policy.custom_branch_policies == true' <<< "$datos") != "true" ]]; then
    problemas+=("no limita el despliegue a main (Deployment branches: Selected branches and tags, solo main)")
  elif ! ramas=$(gh api "repos/$repositorio/environments/$entorno/deployment-branch-policies"); then
    problemas+=("no se pueden leer sus ramas permitidas")
  else
    permitidas=$(jq -r '[.branch_policies[]? | (.type // "branch") + ":" + .name] | sort | join(" ")' <<< "$ramas")
    if [[ "$permitidas" != "branch:main" ]]; then
      problemas+=("permite desplegar desde [${permitidas:-ninguna}] y debe permitir solo la rama main")
    fi
  fi

  revisores=$(jq '[.protection_rules[]? | select(.type == "required_reviewers") | .reviewers[]?] | length' <<< "$datos")
  # Cualquier environment que no sea dev exige aprobación.
  if [[ "$entorno" != "dev" ]] && ((revisores == 0)); then
    problemas+=("no tiene revisores obligatorios (Required reviewers)")
  fi
  if [[ "$entorno" == "prod" ]] && [[ $(jq -r '[.protection_rules[]? | select(.type == "required_reviewers") | .prevent_self_review == true] | length > 0 and all' <<< "$datos") != "true" ]]; then
    problemas+=("quien lanza el despliegue puede aprobarlo (Prevent self-review)")
  fi

  if ((${#problemas[@]} == 0)); then
    echo "$entorno: protegido ($revisores revisor(es), solo la rama main)"
  else
    for problema in "${problemas[@]}"; do
      echo "$entorno: $problema (Settings > Environments > $entorno)" >&2
    done
    fallos=1
  fi
done
exit "$fallos"
