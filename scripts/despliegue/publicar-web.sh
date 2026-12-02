#!/usr/bin/env bash
# Compila la web y la publica: sincroniza el build con el bucket e invalida la caché de CloudFront.
# VITE_API_URL=/api hace que la web llame a su mismo dominio; CloudFront reenvía /api/* al balanceador.
# Con WEB_YA_COMPILADA=si publica apps/web/dist tal como está: la misma compilación pasa por dev, qa y prod.
set -euo pipefail

region="${AWS_REGION:?Falta AWS_REGION}"
bucket="${BUCKET_WEB:?Falta BUCKET_WEB}"
distribucion="${ID_DISTRIBUCION:?Falta ID_DISTRIBUCION}"

if [[ "${WEB_YA_COMPILADA:-}" == "si" ]]; then
  [[ -f apps/web/dist/index.html ]] || { echo "Falta apps/web/dist/index.html: no hay compilación que publicar" >&2; exit 1; }
else
  VITE_API_URL=/api pnpm --filter @hcm/web build
fi
aws s3 sync apps/web/dist "s3://$bucket" --delete --region "$region"
aws cloudfront create-invalidation --distribution-id "$distribucion" --paths "/*" --query Invalidation.Id --output text
