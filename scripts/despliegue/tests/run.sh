#!/usr/bin/env bash
# Pruebas de los scripts de despliegue sin tocar AWS: `aws`, `docker`, `pnpm` y `curl` son falsos y registran
# lo que reciben. Se corre con: bash scripts/despliegue/tests/run.sh
# shellcheck disable=SC2317,SC2329  # las funciones t_* se invocan de forma indirecta desde `caso`
set -uo pipefail

aqui="$(cd "$(dirname "$0")" && pwd)"
scripts="$aqui/.."
scripts_abs="$(cd "$scripts" && pwd)"
export AWS_REGION=us-east-2
export TAREA_JSON="$aqui/tarea-describe.json"

# Los binarios falsos se crean aquí, en una carpeta temporal: no dependen de permisos de archivo ni de cómo se
# copió el repositorio, y `PATH` los encuentra antes que los reales.
falsos="$(mktemp -d)"
trap 'rm -rf "$falsos"' EXIT
export PATH="$falsos:$PATH"

# `aws` falso: registra la llamada y responde según las variables de cada caso.
cat > "$falsos/aws" <<'FIN'
#!/usr/bin/env bash
echo "aws $*" >> "${BITACORA:?}"
case "$1 $2" in
  "secretsmanager describe-secret") if [ "${SECRETOS:-con}" = con ]; then echo "AWSCURRENT"; else echo "None"; fi ;;
  "secretsmanager put-secret-value") echo "version-nueva" ;;
  "ecr describe-images") [ "${IMAGEN_EXISTE:-no}" = si ] || exit 254 ;;
  "ecr get-login-password") echo "token-falso" ;;
  "ecs describe-task-definition") cat "${TAREA_JSON:?}" ;;
  "ecs register-task-definition")
    while [ $# -gt 0 ]; do
      if [ "$1" = "--cli-input-json" ]; then printf '%s' "$2" > "${ENTRADA_TAREA:?}"; fi
      shift
    done
    echo "arn:aws:ecs:us-east-2:111111111111:task-definition/hcm-api:3"
    ;;
  "ecs describe-services") echo "{\"subnets\":[\"subnet-a\",\"subnet-b\"],\"securityGroups\":[\"sg-1\"],\"assignPublicIp\":\"${IP_PUBLICA:-ENABLED}\"}" ;;
  "ecs run-task") if [ "${RUNTASK:-ok}" = ok ]; then echo "arn:aws:ecs:us-east-2:111111111111:task/hcm-cluster/abc"; else echo "None"; fi ;;
  "ecs describe-tasks") echo "${CODIGO_SALIDA:-0}" ;;
  "logs tail") echo "linea de log falsa" ;;
  *) ;;
esac
FIN
# `docker` falso: registra la llamada y, como el real, lee la entrada estándar solo con --password-stdin.
cat > "$falsos/docker" <<'FIN'
#!/usr/bin/env bash
echo "docker $*" >> "${BITACORA:?}"
if [[ "$*" == *"--password-stdin"* ]]; then cat > /dev/null; fi
FIN
cat > "$falsos/pnpm" <<'FIN'
#!/usr/bin/env bash
echo "pnpm $* VITE_API_URL=${VITE_API_URL:-}" >> "${BITACORA:?}"
FIN
cat > "$falsos/curl" <<'FIN'
#!/usr/bin/env bash
echo "curl $*" >> "${BITACORA:?}"
if [[ "$*" == *"/api/health"* ]]; then
  if [ "${CURL_API:-ok}" = ok ]; then echo '{"status":"ok"}'; else exit 22; fi
else
  echo "${CURL_WEB:-200}"
fi
FIN
cat > "$falsos/gh" <<'FIN'
#!/usr/bin/env bash
echo "gh $*" >> "${BITACORA:?}"
# Dos llamadas: el environment y, si limita ramas a una lista, la lista.
SOLO_MAIN='"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}'
REVISORES='"protection_rules":[{"type":"required_reviewers","prevent_self_review":true,"reviewers":[{"type":"User"}]}]'
caso="${PROTECCION:-completa}"
if [[ "$*" == *deployment-branch-policies* ]]; then
  case "$caso" in
    otra-rama) echo '{"branch_policies":[{"name":"main","type":"branch"},{"name":"development","type":"branch"}]}' ;;
    comodin) echo '{"branch_policies":[{"name":"*","type":"branch"}]}' ;;
    etiqueta) echo '{"branch_policies":[{"name":"main","type":"tag"}]}' ;;
    sin-ramas) echo '{"branch_policies":[]}' ;;
    ramas-ilegibles) exit 1 ;;
    *) echo '{"branch_policies":[{"name":"main","type":"branch"}]}' ;;
  esac
  exit 0
fi
case "$caso" in
  completa|otra-rama|comodin|etiqueta|sin-ramas|ramas-ilegibles) echo "{$REVISORES,$SOLO_MAIN}" ;;
  autoaprobacion) echo "{${REVISORES/true/false},$SOLO_MAIN}" ;;
  sin-revisores) echo "{\"protection_rules\":[],$SOLO_MAIN}" ;;
  ramas-protegidas) echo "{$REVISORES,\"deployment_branch_policy\":{\"protected_branches\":true,\"custom_branch_policies\":false}}" ;;
  cualquier-rama) echo "{$REVISORES,\"deployment_branch_policy\":null}" ;;
  *) exit 1 ;;
esac
FIN
chmod +x "$falsos"/*
BITACORA="$(mktemp)"
ENTRADA_TAREA="$(mktemp)"
export BITACORA ENTRADA_TAREA
salida="$(mktemp)"
fallos=0

# Cada prueba corre en un subshell con `set -e` como comando simple: si se la llamara desde un `if`, bash
# ignoraría `set -e` dentro y solo contaría la última línea; así cualquier aserción que falle cuenta.
caso() {
  local nombre=$1
  shift
  : > "$BITACORA"
  (
    set -e
    "$@"
  ) > "$salida" 2>&1
  local estado=$?
  if [[ "$estado" -eq 0 ]]; then
    echo "ok     $nombre"
  else
    echo "FALLA  $nombre"
    sed 's/^/         /' "$salida" | tail -8
    fallos=$((fallos + 1))
  fi
}

ECR="111111111111.dkr.ecr.us-east-2.amazonaws.com/hcm-api"
flujos="$scripts_abs/../../.github/workflows"

t_los_correos_se_tapan() {
  set -e
  local estado=0 errores
  errores="$(mktemp)"
  out=$(bash "$scripts/ocultar-correos.sh" bash -c '
    echo "create aws_sns_topic_subscription.alertas_correo[\"ana.perez+qa@correo.example.pe\"]"
    echo "dos: a_b@x.co,otro-1@sub.dominio.org"
    echo "hcm-api@sha256:0123 sin cambios"
    echo "destroy identidad viejo@example.com" >&2
    exit 2' 2> "$errores") || estado=$?
  [[ "$estado" -eq 2 ]]
  [[ "$out" = 'create aws_sns_topic_subscription.alertas_correo["<correo>"]
dos: <correo>,<correo>
hcm-api@sha256:0123 sin cambios' ]]
  [[ "$(cat "$errores")" = "destroy identidad <correo>" ]]
  rm -f "$errores"
  bash "$scripts/ocultar-correos.sh" true
}

t_los_correos_salen_de_secretos() {
  set -e
  if grep -rnE 'vars\.CORREO' "$flujos"; then return 1; fi
  local llamadas f
  llamadas=$(grep -c 'uses: ./.github/workflows/desplegar-entorno.yml' "$flujos/deploy.yml")
  [[ "$llamadas" -gt 0 ]]
  for f in CORREO_ALERTAS CORREO_REMITENTE; do
    [[ "$(grep -c "$f: \${{ secrets.$f }}" "$flujos/deploy.yml")" -eq "$llamadas" ]]
  done
}

# Todo `terraform plan` o `apply`, revisión del plan, política sobre el plan y listado de direcciones se ejecuta a
# través del filtro. Se miran las líneas que ejecutan, no los comentarios ni los nombres de los pasos.
t_el_plan_pasa_por_el_filtro() {
  set -e
  local sin_filtro
  sin_filtro=$(grep -rnE '(terraform (plan|apply) -|revisar-plan\.sh "|jq -r .\.resource_changes|docker run .*conftest)' "$flujos" \
    | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' | grep -v 'ocultar-correos.sh' || true)
  [[ -z "$sin_filtro" ]] || { echo "$sin_filtro"; return 1; }
  grep -q 'ocultar-correos.sh" terraform apply' "$flujos/desplegar-entorno.yml"
}

t_secretos_existentes_no_se_tocan() {
  set -e
  out=$(SECRETOS=con bash "$scripts/cargar-secretos.sh")
  [[ "$out" == *"ya tiene valor: hcm/doc-encryption-key"* ]]
  [[ $(grep -c "describe-secret" "$BITACORA") -eq 3 ]]
  ! grep -q "put-secret-value" "$BITACORA"
}

t_secretos_nuevos_se_cargan_sin_mostrar_el_valor() {
  set -e
  out=$(SECRETOS=sin bash "$scripts/cargar-secretos.sh")
  [[ $(grep -c "put-secret-value" "$BITACORA") -eq 3 ]]
  while read -r valor; do
    [[ "$out" != *"$valor"* ]]
  done < <(grep "put-secret-value" "$BITACORA" | sed -E 's/.*--secret-string ([^ ]+).*/\1/')
  clave=$(grep "put-secret-value.*doc-encryption-key" "$BITACORA" | sed -E 's/.*--secret-string ([^ ]+).*/\1/')
  [[ $(printf '%s' "$clave" | base64 -d | wc -c) -eq 32 ]]
}

t_imagen_existente_no_se_sube_otra_vez() {
  set -e
  out=$(IMAGEN_EXISTE=si REPOSITORIO_ECR="$ECR" ETIQUETA=abc123 bash "$scripts/publicar-imagen.sh" 2> /dev/null)
  [[ "$out" == "$ECR:abc123" ]]
  ! grep -q "docker push" "$BITACORA"
}

t_imagen_nueva_se_construye_y_se_sube() {
  set -e
  out=$(IMAGEN_EXISTE=no REPOSITORIO_ECR="$ECR" ETIQUETA=abc123 bash "$scripts/publicar-imagen.sh" 2> /dev/null)
  [[ "$out" == "$ECR:abc123" ]]
  grep -q "docker login --username AWS" "$BITACORA"
  grep -q "docker build -f apps/api/Dockerfile -t $ECR:abc123" "$BITACORA"
  grep -q "docker push $ECR:abc123" "$BITACORA"
}

t_registrar_tarea_solo_cambia_la_imagen() {
  set -e
  nueva="$ECR:abc123"
  out=$(bash "$scripts/registrar-tarea.sh" "$nueva")
  [[ "$out" == *"task-definition/hcm-api:3" ]]
  jq -e --arg n "$nueva" '.containerDefinitions[0].image == $n' "$ENTRADA_TAREA" > /dev/null
  # lo demás se conserva
  jq -e '.family == "hcm-api" and .cpu == "256" and .memory == "512" and .networkMode == "awsvpc"
         and (.containerDefinitions[0].environment | length) == 2
         and .containerDefinitions[0].secrets[0].name == "JWT_SECRET"
         and .containerDefinitions[0].logConfiguration.logDriver == "awslogs"
         and .taskRoleArn != null and .executionRoleArn != null' "$ENTRADA_TAREA" > /dev/null
  # los campos que la API rechaza no pasan
  jq -e '(has("revision") or has("status") or has("taskDefinitionArn") or has("registeredAt") or has("compatibilities") or has("requiresAttributes")) | not' "$ENTRADA_TAREA" > /dev/null
  # y no hay ninguna clave fuera de la lista oficial de register-task-definition
  jq -e '[keys[]] - ["containerDefinitions","cpu","enableFaultInjection","ephemeralStorage","executionRoleArn","family","inferenceAccelerators","ipcMode","memory","networkMode","pidMode","placementConstraints","proxyConfiguration","requiresCompatibilities","runtimePlatform","tags","taskRoleArn","volumes"] | length == 0' "$ENTRADA_TAREA" > /dev/null
}

t_imagen_construida_se_sube_sin_reconstruir() {
  set -e
  out=$(IMAGEN_LOCAL=hcm-api:abc123 IMAGEN_EXISTE=no REPOSITORIO_ECR="$ECR" ETIQUETA=abc123 bash "$scripts/publicar-imagen.sh" 2> /dev/null)
  [[ "$out" == "$ECR:abc123" ]]
  grep -q "docker tag hcm-api:abc123 $ECR:abc123" "$BITACORA"
  grep -q "docker push $ECR:abc123" "$BITACORA"
  ! grep -q "docker build" "$BITACORA"
}

t_web_ya_compilada_no_se_vuelve_a_compilar() {
  set -e
  local raiz
  raiz=$(mktemp -d)
  mkdir -p "$raiz/apps/web/dist"
  echo "<html></html>" > "$raiz/apps/web/dist/index.html"
  (cd "$raiz" && WEB_YA_COMPILADA=si BUCKET_WEB=hcm-web-1 ID_DISTRIBUCION=E1ABC bash "$scripts_abs/publicar-web.sh" > /dev/null)
  rm -rf "$raiz"
  grep -q "s3 sync apps/web/dist s3://hcm-web-1 --delete" "$BITACORA"
  ! grep -q "pnpm" "$BITACORA"
}

t_web_ya_compilada_sin_compilacion_falla() {
  local raiz
  raiz=$(mktemp -d)
  if (cd "$raiz" && WEB_YA_COMPILADA=si BUCKET_WEB=hcm-web-1 ID_DISTRIBUCION=E1ABC bash "$scripts_abs/publicar-web.sh" > /dev/null 2>&1); then
    return 1
  fi
  rm -rf "$raiz"
  ! grep -q "s3 sync" "$BITACORA"
}

proteccion() { PROTECCION="$1" GITHUB_REPOSITORY=duenio/repo bash "$scripts/verificar-proteccion.sh" "${@:2}" 2>&1; }
# rechaza <caso> <texto esperado> <environment>...: debe fallar y decir por qué.
rechaza() {
  local out
  if out=$(proteccion "$1" "${@:3}"); then
    echo "aceptó $1 en ${*:3}"
    return 1
  fi
  [[ "$out" == *"$2"* ]] || { echo "$out"; return 1; }
}

t_environments_protegidos_pasan() {
  set -e
  out=$(proteccion completa dev qa prod)
  [[ "$out" == *"dev: protegido"* && "$out" == *"qa: protegido"* && "$out" == *"prod: protegido"* ]]
  grep -q "gh api repos/duenio/repo/environments/prod" "$BITACORA"
  grep -q "gh api repos/duenio/repo/environments/dev/deployment-branch-policies" "$BITACORA"
}

t_environment_sin_revisores_bloquea() {
  set -e
  rechaza sin-revisores "revisores obligatorios" qa
  rechaza sin-revisores "revisores obligatorios" prod
}

t_dev_no_necesita_revisores_pero_si_solo_main() {
  set -e
  proteccion sin-revisores dev > /dev/null
  rechaza cualquier-rama "no limita el despliegue a main" dev
  rechaza otra-rama "development" dev
}

t_environment_abierto_a_cualquier_rama_bloquea() {
  set -e
  rechaza cualquier-rama "no limita el despliegue a main" prod
  rechaza ramas-protegidas "no limita el despliegue a main" qa
}

t_ramas_distintas_de_main_bloquean() {
  set -e
  rechaza otra-rama "branch:development" qa
  rechaza comodin "branch:*" prod
  rechaza etiqueta "tag:main" prod
  rechaza sin-ramas "ninguna" qa
  rechaza ramas-ilegibles "no se pueden leer sus ramas" qa
}

t_environment_ilegible_bloquea() {
  rechaza error "no existe o no se puede leer" prod
}

t_prod_con_autoaprobacion_bloquea() {
  rechaza autoaprobacion "puede aprobarlo" prod
}

t_qa_admite_autoaprobacion() {
  proteccion autoaprobacion qa > /dev/null
}

# plan_con <tipo> <acciones en JSON>: escribe un plan mínimo con un recurso y devuelve su ruta.
plan_con() {
  local f
  f=$(mktemp)
  printf '{"format_version":"1.2","resource_changes":[{"address":"module.x.%s.y","type":"%s","change":{"actions":%s}}]}' "$1" "$1" "$2" > "$f"
  echo "$f"
}

t_plan_sin_destrucciones_pasa() {
  set -e
  bash "$scripts/revisar-plan.sh" "$(plan_con aws_db_instance '["update"]')" > /dev/null
  bash "$scripts/revisar-plan.sh" "$(plan_con aws_s3_bucket '["create"]')" > /dev/null
  printf '{"format_version":"1.2"}' > "$salida.plan"
  bash "$scripts/revisar-plan.sh" "$salida.plan" > /dev/null
}

t_plan_que_reemplaza_datos_se_detiene() {
  set -e
  local tipo acciones
  for tipo in aws_db_instance aws_s3_bucket aws_secretsmanager_secret aws_cognito_user_pool aws_dynamodb_table aws_kms_key aws_sqs_queue; do
    for acciones in '["delete","create"]' '["create","delete"]' '["delete"]' '["forget"]'; do
      if bash "$scripts/revisar-plan.sh" "$(plan_con "$tipo" "$acciones")" > /dev/null 2>&1; then
        echo "dejó pasar $tipo $acciones"
        return 1
      fi
    done
  done
}

t_reemplazo_sin_datos_solo_avisa() {
  set -e
  out=$(bash "$scripts/revisar-plan.sh" "$(plan_con aws_ecs_task_definition '["delete","create"]')")
  [[ "$out" == *"aviso"* && "$out" == *"puede continuar"* ]]
}

t_plan_que_borra_logs_usuarios_respaldos_o_el_dominio_se_detiene() {
  set -e
  local tipo
  for tipo in aws_cloudwatch_log_group aws_cognito_user_group aws_cloudfront_distribution aws_s3_bucket_versioning aws_backup_plan aws_backup_selection aws_ecr_repository aws_route53_zone aws_vpc; do
    if bash "$scripts/revisar-plan.sh" "$(plan_con "$tipo" '["delete"]')" > /dev/null 2>&1; then
      echo "dejó pasar borrar $tipo"
      return 1
    fi
  done
}

# cambio_en <tipo> <antes en JSON> <después en JSON>: plan con una modificación sin reemplazo.
cambio_en() {
  local f
  f=$(mktemp)
  printf '{"format_version":"1.2","resource_changes":[{"address":"module.x.%s.y","type":"%s","change":{"actions":["update"],"before":%s,"after":%s}}]}' "$1" "$1" "$2" "$3" > "$f"
  echo "$f"
}

t_plan_que_quita_protecciones_se_detiene() {
  set -e
  local tipo antes despues
  while IFS='|' read -r tipo antes despues; do
    if bash "$scripts/revisar-plan.sh" "$(cambio_en "$tipo" "$antes" "$despues")" > /dev/null 2>&1; then
      echo "dejó pasar $tipo $antes -> $despues"
      return 1
    fi
  done <<'CASOS'
aws_db_instance|{"deletion_protection":true}|{"deletion_protection":false}
aws_db_instance|{"skip_final_snapshot":false}|{"skip_final_snapshot":true}
aws_db_instance|{"backup_retention_period":7}|{"backup_retention_period":0}
aws_db_instance|{"identifier":"hcm-db"}|{"identifier":"hcm-dev-db"}
aws_cognito_user_pool|{"deletion_protection":"ACTIVE"}|{"deletion_protection":"INACTIVE"}
aws_dynamodb_table|{"deletion_protection_enabled":true}|{"deletion_protection_enabled":false}
aws_dynamodb_table|{"point_in_time_recovery":[{"enabled":true}]}|{"point_in_time_recovery":[{"enabled":false}]}
aws_dynamodb_table|{"point_in_time_recovery":[{"enabled":true}]}|{"point_in_time_recovery":[]}
aws_s3_bucket_versioning|{"versioning_configuration":[{"status":"Enabled"}]}|{"versioning_configuration":[{"status":"Suspended"}]}
aws_s3_bucket|{"force_destroy":false}|{"force_destroy":true}
aws_backup_vault|{"force_destroy":false}|{"force_destroy":true}
aws_ecr_repository|{"force_delete":false}|{"force_delete":true}
aws_kms_key|{"is_enabled":true}|{"is_enabled":false}
CASOS
}

t_plan_que_cambia_otras_cosas_o_agrega_protecciones_pasa() {
  set -e
  local tipo antes despues
  while IFS='|' read -r tipo antes despues; do
    if ! bash "$scripts/revisar-plan.sh" "$(cambio_en "$tipo" "$antes" "$despues")" > /dev/null; then
      echo "detuvo $tipo $antes -> $despues"
      return 1
    fi
  done <<'CASOS'
aws_db_instance|{"deletion_protection":false,"backup_retention_period":1,"identifier":"hcm-db","instance_class":"db.t4g.micro"}|{"deletion_protection":true,"backup_retention_period":7,"identifier":"hcm-db","instance_class":"db.t4g.small"}
aws_db_instance|{"skip_final_snapshot":true}|{"skip_final_snapshot":true,"tags":{"Env":"dev"}}
aws_s3_bucket|{"force_destroy":true,"tags":{}}|{"force_destroy":true,"tags":{"Env":"dev"}}
aws_s3_bucket_versioning|{"versioning_configuration":[{"status":"Suspended"}]}|{"versioning_configuration":[{"status":"Enabled"}]}
aws_cloudfront_distribution|{"enabled":true}|{"enabled":true,"comment":"x"}
CASOS
}

# Cada acción que un rol del proyecto pide tiene que estar dentro del límite de permisos: si no, AWS la niega aunque
# la política del rol la conceda.
t_el_limite_cubre_lo_que_piden_los_roles() {
  set -e
  local raiz permitidas pedidas accion patron cubierta faltan=0
  raiz="$(cd "$scripts_abs/../.." && pwd)"
  permitidas=$(sed -n '/^resource "aws_iam_policy" "limite_permisos"/,/^}/p' "$raiz/infra/modules/github-oidc/main.tf" |
    sed 's/#.*//' | grep -oE '"[a-z0-9-]+:[A-Za-z0-9*]+"' | tr -d '"')
  pedidas=$(cat "$raiz"/infra/modules/{computo,trabajadores,respaldo}/main.tf |
    sed -e 's/#.*//' -e '/^ *action  *=/d' | grep -oE '"[a-z0-9-]+:[A-Z][A-Za-z0-9]*"' | tr -d '"' | grep -v '^sts:' | sort -u)
  [[ -n "$permitidas" && -n "$pedidas" ]]
  for accion in $pedidas; do
    cubierta=no
    for patron in $permitidas; do
      # shellcheck disable=SC2053 # el patrón del límite lleva comodines a propósito
      if [[ "$accion" == $patron ]]; then cubierta=si; break; fi
    done
    if [[ "$cubierta" == no ]]; then echo "fuera del límite: $accion"; faltan=1; fi
  done
  ((faltan == 0))
}

t_plan_ilegible_se_detiene() {
  local f
  if bash "$scripts/revisar-plan.sh" /no/existe.json > /dev/null 2>&1; then return 1; fi
  f=$(mktemp)
  echo "no es json" > "$f"
  if bash "$scripts/revisar-plan.sh" "$f" > /dev/null 2>&1; then return 1; fi
}

t_migracion_correcta() {
  set -e
  out=$(CLUSTER=hcm-cluster SERVICIO=hcm-api bash "$scripts/migrar-bd.sh" "arn:aws:ecs:us-east-2:1:task-definition/hcm-api:3")
  [[ "$out" == *"migraciones aplicadas"* ]]
  grep -q "run-task" "$BITACORA"
  grep -q "subnets=\[subnet-a,subnet-b\],securityGroups=\[sg-1\],assignPublicIp=ENABLED" "$BITACORA"
  grep -q "node src/db/migrate.js" "$BITACORA"
  grep -q -- "--task-definition arn:aws:ecs:us-east-2:1:task-definition/hcm-api:3" "$BITACORA"
}

t_migracion_en_red_privada_sin_ip_publica() {
  set -e
  IP_PUBLICA=DISABLED CLUSTER=hcm-cluster SERVICIO=hcm-api bash "$scripts/migrar-bd.sh" "arn:x" > /dev/null
  grep -q "assignPublicIp=DISABLED" "$BITACORA"
  ! grep -q "assignPublicIp=ENABLED" "$BITACORA"
}

t_migracion_con_codigo_distinto_de_cero_falla() {
  if CODIGO_SALIDA=1 CLUSTER=hcm-cluster SERVICIO=hcm-api bash "$scripts/migrar-bd.sh" "arn:x" > /dev/null 2>&1; then
    return 1
  fi
  grep -q "logs tail" "$BITACORA"
}

t_migracion_sin_tarea_falla() {
  ! RUNTASK=no CLUSTER=hcm-cluster SERVICIO=hcm-api bash "$scripts/migrar-bd.sh" "arn:x" > /dev/null 2>&1
}

t_lambdas_actualizan_las_cuatro() {
  set -e
  bash "$scripts/actualizar-lambdas.sh" > /dev/null
  [[ $(grep -c "lambda update-function-code" "$BITACORA") -eq 4 ]]
  for f in proyector normalizador recordatorios notificador; do
    grep -q "update-function-code.*--function-name hcm-$f.*fileb://workers/dist/$f.zip" "$BITACORA"
  done
}

t_lambdas_actualizan_solo_las_desplegadas() {
  set -e
  FUNCIONES="proyector notificador carga-masiva" PREFIJO_FUNCIONES=hcm-dev bash "$scripts/actualizar-lambdas.sh" > /dev/null
  [[ $(grep -c "lambda update-function-code" "$BITACORA") -eq 3 ]]
  grep -q "update-function-code.*--function-name hcm-dev-carga-masiva.*fileb://workers/dist/carga-masiva.zip" "$BITACORA"
}

# Si una lista olvida una función, el plan o el despliegue fallan por un .zip inexistente.
t_las_listas_de_funciones_coinciden() {
  set -e
  local raiz="$scripts_abs/../.." empaquetadas terraform f
  empaquetadas=$(sed -n 's/^const FUNCIONES = \[\(.*\)\];$/\1/p' "$raiz/apps/api/scripts/empaquetar-trabajadores.js" | tr -d '",' | tr ' ' '\n' | sort)
  [[ -n "$empaquetadas" ]]
  for f in "$raiz"/.github/workflows/*.yml; do
    if grep -q "for f in proyector" "$f"; then
      [[ "$(sed -n 's/^ *for f in \(proyector.*\); do$/\1/p' "$f" | tr ' ' '\n' | sort)" == "$empaquetadas" ]]
    fi
  done
  # Cada función del módulo trabajadores tiene su punto de entrada y se empaqueta.
  terraform=$(sed -n 's/^    "\{0,1\}\([a-z][a-z-]*\)"\{0,1\} = {$/\1/p' "$raiz/infra/modules/trabajadores/main.tf" | sort)
  [[ "$terraform" == "$empaquetadas" ]]
  for f in $empaquetadas; do [[ -f "$raiz/apps/api/src/lambdas/$f.js" ]]; done
}

t_web_se_compila_con_api_relativa_y_se_invalida_la_cache() {
  set -e
  BUCKET_WEB=hcm-web-1 ID_DISTRIBUCION=E1ABC bash "$scripts/publicar-web.sh" > /dev/null
  grep -q "pnpm --filter @hcm/web build VITE_API_URL=/api" "$BITACORA"
  grep -q "s3 sync apps/web/dist s3://hcm-web-1 --delete" "$BITACORA"
  grep -q "create-invalidation --distribution-id E1ABC --paths /\*" "$BITACORA"
}

t_humo_correcto() {
  set -e
  out=$(PAUSA=0 bash "$scripts/probar-humo.sh" ejemplo.cloudfront.net)
  [[ "$out" == *"la API responde sana"* && "$out" == *"la web se sirve"* ]]
}

t_humo_falla_si_la_api_no_responde() {
  ! CURL_API=mal INTENTOS=2 PAUSA=0 bash "$scripts/probar-humo.sh" ejemplo.cloudfront.net > /dev/null 2>&1
}

t_humo_falla_si_la_web_no_da_200() {
  ! CURL_WEB=502 PAUSA=0 bash "$scripts/probar-humo.sh" ejemplo.cloudfront.net > /dev/null 2>&1
}

caso "los correos se tapan sin cambiar el código de salida" t_los_correos_se_tapan
caso "los workflows leen los correos de secretos" t_los_correos_salen_de_secretos
caso "lo que muestra el plan pasa por el filtro de correos" t_el_plan_pasa_por_el_filtro
caso "secretos existentes no se tocan" t_secretos_existentes_no_se_tocan
caso "secretos nuevos se cargan sin mostrar el valor" t_secretos_nuevos_se_cargan_sin_mostrar_el_valor
caso "imagen existente no se sube otra vez" t_imagen_existente_no_se_sube_otra_vez
caso "imagen nueva se construye y se sube" t_imagen_nueva_se_construye_y_se_sube
caso "la nueva tarea solo cambia la imagen" t_registrar_tarea_solo_cambia_la_imagen
caso "una imagen ya construida se sube sin reconstruir" t_imagen_construida_se_sube_sin_reconstruir
caso "una web ya compilada no se vuelve a compilar" t_web_ya_compilada_no_se_vuelve_a_compilar
caso "sin compilación no se publica la web" t_web_ya_compilada_sin_compilacion_falla
caso "environments protegidos pasan" t_environments_protegidos_pasan
caso "un environment sin revisores bloquea" t_environment_sin_revisores_bloquea
caso "dev no necesita revisores, pero solo despliega desde main" t_dev_no_necesita_revisores_pero_si_solo_main
caso "ramas distintas de main bloquean" t_ramas_distintas_de_main_bloquean
caso "un environment abierto a cualquier rama bloquea" t_environment_abierto_a_cualquier_rama_bloquea
caso "un environment que no se puede leer bloquea" t_environment_ilegible_bloquea
caso "prod con autoaprobación bloquea" t_prod_con_autoaprobacion_bloquea
caso "qa admite que apruebe quien despliega" t_qa_admite_autoaprobacion
caso "un plan sin destrucciones pasa" t_plan_sin_destrucciones_pasa
caso "un plan que reemplaza datos se detiene" t_plan_que_reemplaza_datos_se_detiene
caso "borrar logs, usuarios, respaldos o el dominio detiene el plan" t_plan_que_borra_logs_usuarios_respaldos_o_el_dominio_se_detiene
caso "quitar una protección sin reemplazar detiene el plan" t_plan_que_quita_protecciones_se_detiene
caso "otros cambios y agregar protecciones pasan" t_plan_que_cambia_otras_cosas_o_agrega_protecciones_pasa
caso "un reemplazo sin datos solo avisa" t_reemplazo_sin_datos_solo_avisa
caso "un plan ilegible se detiene" t_plan_ilegible_se_detiene
caso "el límite de permisos cubre lo que piden los roles" t_el_limite_cubre_lo_que_piden_los_roles
caso "migración correcta" t_migracion_correcta
caso "migración en red privada sin IP pública" t_migracion_en_red_privada_sin_ip_publica
caso "migración con código distinto de 0 falla" t_migracion_con_codigo_distinto_de_cero_falla
caso "migración sin tarea falla" t_migracion_sin_tarea_falla
caso "las cuatro Lambdas se actualizan" t_lambdas_actualizan_las_cuatro
caso "se actualizan solo las Lambdas desplegadas" t_lambdas_actualizan_solo_las_desplegadas
caso "las listas de funciones coinciden" t_las_listas_de_funciones_coinciden
caso "la web usa /api y se invalida la caché" t_web_se_compila_con_api_relativa_y_se_invalida_la_cache
caso "prueba de humo correcta" t_humo_correcto
caso "prueba de humo falla si la API no responde" t_humo_falla_si_la_api_no_responde
caso "prueba de humo falla si la web no da 200" t_humo_falla_si_la_web_no_da_200

rm -f "$BITACORA" "$ENTRADA_TAREA" "$salida"
echo
if [[ "$fallos" -eq 0 ]]; then echo "todas las pruebas pasan"; else echo "$fallos prueba(s) fallan"; fi
exit "$fallos"
