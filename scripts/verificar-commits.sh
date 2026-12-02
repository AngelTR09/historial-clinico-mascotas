#!/usr/bin/env bash
# Revisa los commits de un pull request: Conventional Commits y sin coautoría de agentes de IA.
#   verificar-commits.sh <base>..<head>
# Con RAMA=<nombre> revisa además que la rama siga GitHub Flow (<tipo>/<nombre-corto>).
# Formato: tipo(scope): descripción en minúscula, sin punto final. Los commits de fusión no se revisan.
set -euo pipefail

rango="${1:?Uso: verificar-commits.sh <base>..<head>}"
tipos='build|chore|ci|docs|feat|fix|perf|refactor|revert|style|test'
formato="^($tipos)(\([a-z0-9-]+\))?!?: [^[:upper:][:space:]].*[^.[:space:]]$"
coautor_ia='^[[:space:]]*co-authored-by:.*(claude|anthropic|openai|chatgpt|copilot|codex|gemini|cursor|devin)'
fallos=0

lista=$(git rev-list --no-merges "$rango")
for sha in $lista; do
  asunto=$(git log -1 --format=%s "$sha")
  if ! [[ "$asunto" =~ $formato ]]; then
    echo "${sha:0:9}: no sigue Conventional Commits: $asunto" >&2
    fallos=1
  fi
  if git log -1 --format=%B "$sha" | grep -qiE "$coautor_ia"; then
    echo "${sha:0:9}: declara a un agente de IA como coautor (Co-authored-by)" >&2
    fallos=1
  fi
done

if [[ -n "${RAMA:-}" && ! "$RAMA" =~ ^(($tipos|infra)/[a-z0-9][a-z0-9-]*|dependabot/.+)$ ]]; then
  echo "la rama '$RAMA' no sigue <tipo>/<nombre-corto> (por ejemplo feat/ocr-textract o infra/env-qa)" >&2
  fallos=1
fi

if ((fallos == 0)); then
  echo "commits correctos"
fi
exit "$fallos"
