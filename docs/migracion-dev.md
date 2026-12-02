# Migración de `dev` a tres entornos

**Estado: BLOQUEADO el despliegue sobre un `dev` ya desplegado**, hasta tener los respaldos verificados, el plan real
revisado y las aprobaciones del apartado 4 (una propuesta que el equipo tiene que confirmar). Integrar el código no despliega nada mientras no exista la variable
`DESPLIEGUE_ACTIVO`.

Nada de esto se ha ejecutado contra AWS: los comandos no están ensayados y no se puede garantizar que la migración
sea sin riesgo. **No se destruye `dev` en ningún paso.** `dev` tiene la protección contra borrado apagada, sus
secretos se eliminan sin plazo de recuperación y su base se borra sin instantánea final: un `destroy` no se deshace.

## Qué cambia y qué no

| En `dev` | Antes | Después |
|---|---|---|
| Prefijo de los recursos | `hcm` | `hcm` (se conserva) |
| Clave del estado | `lab09/dev/terraform.tfstate` | La misma |
| Rol de despliegue | `lab09-github-actions-dev` | El mismo; se le niegan los nombres de qa, prod y GitHub |
| Rama que despliega | `development` | `main` |

Cambiar el prefijo de `dev` (por ejemplo a `hcm-dev`) renombraría la base, los buckets, los secretos de cifrado y el
pool de usuarios. Terraform los reemplazaría y se perderían los datos. No hacerlo.

### Lo que se simuló

Con un proveedor de AWS falso: se aplicó el código de partida y sobre ese estado se planeó el de este cambio.

| Punto de partida | Parte | Resultado |
|---|---|---|
| `main` (`4d60012`) | `dev` | 144 recursos, **0 con cambios** |
| `main` (`4d60012`) | bootstrap | 3 movimientos de estado (rol, política y adjunto de dev), 2 actualizaciones en sitio (política de dev y lectura del rol de plan), 4 altas (rol, política y adjunto de qa; negación de nombres para dev), 0 borrados |
| `development` (`3bb45f9`) | `dev` | 12 cambios, de trabajo fusionado antes de este: se crean la política de cabeceras de CloudFront y dos notificaciones de bucket; la regla de entrada del ALB se reemplaza por otro tipo de recurso; **se borra el tema SNS de recordatorios**; se actualizan la distribución, el grupo de parámetros de RDS, el plan de respaldo, un parámetro SSM (pasa a cifrado), la política y la Lambda de recordatorios. Ninguno de los borrados guarda datos |

La simulación compara configuración. **No sustituye al plan real**: no sabe qué hay desplegado, no detecta cambios
hechos a mano y no distingue una actualización de un reemplazo. No está confirmado qué versión corre hoy en `dev`.

## 0. Antes de empezar

1. No definir `DESPLIEGUE_ACTIVO`.
2. Avisar al equipo que no suba nada a `development`: esa rama conserva el workflow anterior, que despliega con un
   push. Al limitar el environment `dev` a `main` (paso 5) deja de poder asumir el rol.
3. Anotar quién ejecuta, la fecha y el commit de `main`.

## 1. ¿Existe `dev`?

```bash
cd infra/envs/dev
cp backend.example.hcl backend.hcl      # completar con las salidas del bootstrap
terraform init -backend-config=backend.hcl
terraform state list | wc -l
```

Con `0` no hay nada que migrar: saltar al apartado 3 y revisar el plan igualmente.

## 2. Respaldos

Fuera del repositorio y en un disco cifrado: **el estado contiene secretos y las evidencias son datos personales**.

```bash
umask 077
R="$HOME/respaldos-hcm/$(date +%F)"; mkdir -p "$R"
CUENTA=$(aws sts get-caller-identity --query Account --output text)
export AWS_REGION=us-east-2

# Estado de dev (desde infra/envs/dev) y del bootstrap (desde infra/envs/bootstrap)
terraform state pull > "$R/dev.tfstate"
(cd ../bootstrap && terraform state pull > "$R/bootstrap.tfstate")
jq '{serial, lineage, recursos: (.resources | length)}' "$R/dev.tfstate" "$R/bootstrap.tfstate"
aws s3api list-object-versions --bucket "<bucket de estado>" --prefix lab09/dev/terraform.tfstate > "$R/versiones-estado.json"

# Base de datos
FOTO="hcm-antes-entornos-$(date +%Y%m%d)"
aws rds create-db-snapshot --db-instance-identifier hcm-postgres --db-snapshot-identifier "$FOTO"
aws rds wait db-snapshot-available --db-snapshot-identifier "$FOTO"

# Evidencias
aws s3 sync "s3://hcm-evidencias-$CUENTA" "$R/evidencias"
aws s3 ls "s3://hcm-evidencias-$CUENTA" --recursive --summarize | tail -2 | tee "$R/evidencias-conteo.txt"

# Ficha pública (se puede reconstruir desde la base)
aws dynamodb create-backup --table-name hcm-public-profile --backup-name "$FOTO"

# Usuarios de Cognito (las contraseñas no se pueden exportar)
aws cognito-idp list-user-pools --max-results 20
aws cognito-idp list-users --user-pool-id "<id del pool hcm-usuarios>" > "$R/usuarios-cognito.json"

# Secretos y clave: comprobar que existen. NO exportar sus valores.
for s in doc-encryption-key doc-hmac-pepper firma-acceso-vet; do
  aws secretsmanager describe-secret --secret-id "hcm/$s" --query '[Name, VersionIdsToStages]'
done
aws kms describe-key --key-id alias/hcm-datos --query KeyMetadata.KeyState
```

La instantánea queda cifrada con `alias/hcm-datos` y los documentos de los dueños con `hcm/doc-encryption-key`: sin
esa clave y ese secreto, el respaldo no sirve. Comprobar que cada archivo no está vacío y que los conteos cuadran.

## 3. Plan real, sin aplicar

```bash
pnpm install --frozen-lockfile && pnpm trabajadores:empaquetar

cd infra/envs/bootstrap
terraform plan -out=boot.tfplan
terraform show -json boot.tfplan > boot.json
bash ../../../scripts/despliegue/revisar-plan.sh boot.json

cd ../dev
terraform plan -var='owner=<responsable>' -var='correos_alerta=["<correo>"]' -var='correo_remitente=<correo>' -out=dev.tfplan
terraform show -json dev.tfplan > dev.json
bash ../../../scripts/despliegue/revisar-plan.sh dev.json
terraform show dev.tfplan | less
```

Se puede continuar solo si:

- `revisar-plan.sh` no bloquea ninguno de los dos planes;
- no cambia ningún `name`, `identifier`, `bucket`, `function_name` ni la descripción de una política de IAM;
- cada cambio está explicado por la tabla de la simulación o por un pull request concreto.

Los `.tfplan` y `.json` contienen valores sensibles: borrarlos al terminar.

## 4. Aprobaciones (propuesta por confirmar)

Esta tabla **no viene de la guía, del curso ni de una regla del proyecto**: es una propuesta hecha al preparar este
cambio, porque la migración no se puede ensayar sin tocar AWS. La guía solo deja abierta la decisión sobre quién
aprueba `qa` y `prod` (decisión 7). El equipo puede reducirla, ampliarla o sustituirla; mientras no decida, no se
aplica.

| Qué se propone aprobar | Quién | Fecha y firma |
|---|---|---|
| Respaldos verificados (apartado 2) | Responsable de la cuenta de AWS: **por definir** | |
| Planes revisados (apartado 3) | Una persona distinta de quien aplica: **por definir** | |
| Aplicar el bootstrap y desplegar `dev` | Responsable del proyecto: **por definir** | |

Con la propuesta tal cual, sin las tres no se aplica.

## 5. Aplicar

1. `cd infra/envs/bootstrap && terraform apply boot.tfplan` (el plan revisado, no uno nuevo).
2. Configurar GitHub (`docs/flujo-y-entornos.md`), con `dev` limitado a `main`. Para el primer despliegue, poner
   también un revisor obligatorio en `dev`.
3. `DESPLIEGUE_ACTIVO=true`. El workflow despliega `dev` y se detiene antes de `qa`, que pide aprobación.
4. Comprobar: prueba de humo, inicio de sesión, la ficha pública, los mismos conteos de evidencias, los tres secretos
   sin versiones nuevas y `terraform plan` sin cambios.

## Si el plan destruye algo

No aplicar. El despliegue se detiene solo en `revisar-plan.sh`. Buscar la causa (prefijo distinto, un bloque `moved`
que falta, un cambio hecho a mano o un pull request anterior) y corregirla por pull request. Si el reemplazo fuera
necesario, **queda bloqueado** hasta que quienes el equipo designe en el apartado 4 aprueben por escrito qué datos se
pierden y cómo se restauran.

## Recuperación

No ensayada. Ante la duda, parar y no ejecutar `destroy` ni borrar recursos.

| Situación | Qué hacer |
|---|---|
| El apply falla a medias | El estado refleja lo que sí se hizo. Corregir la causa, volver a planear, pasar `revisar-plan.sh` y aplicar. |
| El estado quedó dañado o se perdió | Restaurar la versión anterior del objeto en el bucket de estado: `aws s3api copy-object --bucket <b> --key lab09/dev/terraform.tfstate --copy-source "<b>/lab09/dev/terraform.tfstate?versionId=<id anterior>"`. Después `terraform plan` y comparar con `$R/dev.tfstate`. No usar `state push -force` sin una segunda persona. |
| Volver al código anterior | Revertir por pull request. En el bootstrap, antes de aplicar el código anterior, devolver las direcciones: `terraform state mv 'module.github_oidc.aws_iam_role.despliegue["dev"]' module.github_oidc.aws_iam_role.despliegue`, y lo mismo con `aws_iam_policy.despliegue` y `aws_iam_role_policy_attachment.despliegue`. Revisar que el plan solo borre lo de qa. |
| Datos de la base dañados | Restaurar la instantánea en una instancia **nueva** (`aws rds restore-db-instance-from-db-snapshot --db-instance-identifier hcm-postgres-restaurada --db-snapshot-identifier "$FOTO"`) con la misma subred y grupo de seguridad. Sustituir la original (renombrar ambas y volver a importar en Terraform) requiere aprobación y ayuda de alguien que lo haya hecho. |
| Falta una evidencia | El bucket tiene versionado; si no basta, subirla desde `$R/evidencias`. |
| La API falla tras migrar la base | Las migraciones solo agregan: volver a la definición de tarea anterior en ECS. |
