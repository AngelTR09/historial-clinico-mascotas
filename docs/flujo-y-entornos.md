# Flujo de trabajo y entornos

## GitHub Flow

1. Partir de `main` al día y crear una rama corta: `feat/…`, `fix/…`, `infra/…`, `docs/…`, `chore/…` o `ci/…`.
2. Abrir un pull request hacia `main`. Corren CI (incluida la revisión de rama y commits) e Infra (calidad y plan de
   dev, qa y prod).
3. Otra persona revisa y aprueba. Quien sube no fusiona.
4. La fusión a `main` dispara el despliegue. Ninguna otra rama llega a AWS; ya no existe la rama `development`.

Commits: `tipo(scope): descripción imperativa en minúsculas`, sin punto final. El cuerpo explica el motivo y cita
los requisitos (`Refs: RNF 03`). `scripts/verificar-commits.sh` lo comprueba en el pull request y rechaza un
`Co-authored-by` que nombre a un agente de IA.

## Promoción dev → qa → prod

`deploy.yml` construye una sola vez la imagen de la API, la web y las Lambdas, y despliega esos mismos paquetes en
cada entorno (`desplegar-entorno.yml`):

| Paso | Qué lo detiene |
|---|---|
| CI e Infra | Cualquier prueba o análisis en rojo |
| Protección | Algún environment que admita una rama distinta de `main`; `qa` (y `prod`, si está habilitado) sin revisores obligatorios; `prod` permitiendo aprobar el propio despliegue |
| dev | Plan, políticas OPA, apply, migración o prueba de humo |
| qa | Además, la aprobación del environment `qa` |
| prod | **Bloqueado** (`docs/habilitar-prod.md`); habilitado, además la aprobación del environment `prod` |

Los paquetes se guardan 30 días: una aprobación más tardía exige volver a correr el workflow completo. Si hay una
ejecución en espera de aprobación y llega otra más nueva al mismo entorno, GitHub conserva solo la última en espera.
No aprobar una ejecución anterior a la que ya está desplegada.

En cada entorno, antes del apply, `revisar-plan.sh` detiene el despliegue si el plan:

- destruye, reemplaza o deja de gestionar la base, un bucket o su versionado, una tabla, una clave, un secreto, el
  user pool o un grupo, una cola, el repositorio de imágenes, un grupo de logs, el respaldo, la distribución de
  CloudFront (su dominio va en los QR), la zona DNS, la VPC o una subred;
- quita, sin reemplazar, una protección: contra borrado, instantánea final, días de respaldo, recuperación de la
  tabla, versionado, borrado con contenido o la clave habilitada; o cambia el identificador de la base.

Apagar una opción ya desplegada (por ejemplo `ocr_habilitado`) borra su grupo de logs y también lo detiene: se hace
a mano, con aprobación. La guarda no ve borrados por otras vías (como una regla que caduque objetos): el plan lo
sigue leyendo una persona.

## Qué separa a los entornos

| | dev | qa | prod |
|---|---|---|---|
| Directorio | `infra/envs/dev` | `infra/envs/qa` | `infra/envs/prod` |
| Estado | `lab09/dev/terraform.tfstate` | `lab09/qa/terraform.tfstate` | `lab09/prod/terraform.tfstate` |
| Prefijo de recursos | `hcm-*` (el que ya tenía) | `hcm-qa-*` | `hcm-prod-*` |
| Rol de despliegue | `lab09-github-actions-dev` | `lab09-github-actions-qa` | No se crea hasta habilitar prod |
| Protección contra borrado | No | No | Sí |
| Multi-AZ y tareas mínimas por defecto | No, 1 | No, 1 | No, 1 (los RNF 08 y 11 piden subirlo) |

Comparten la cuenta de AWS, el bucket de estado (con claves distintas), el proveedor OIDC y el rol de solo lectura
del plan. Cada rol de despliegue tiene negado lo etiquetado con el `Env` de otro entorno.

**Límite conocido del aislamiento:** cada rol de despliegue puede crear roles `hcm-<entorno>-*` y escribirles
políticas sin un límite de permisos. Un pipeline comprometido podría crear con eso un rol más amplio que el suyo. La
separación protege de errores y de configuraciones cruzadas, no de un atacante con control del workflow. Cerrarlo
requiere un *permissions boundary* obligatorio, que queda pendiente.

`dev` conserva el prefijo `hcm` para no reemplazar sus recursos (`docs/migracion-dev.md`). Como `hcm-*` también
abarca los nombres de qa, de prod y de los roles de GitHub, el rol de dev los tiene negados expresamente.

Las opciones de cada entorno son variables con valor por defecto en `infra/envs/<entorno>/variables.tf`. Cambiarlas
es un pull request, así el plan del PR y el despliegue usan lo mismo. Los `.tfvars` siguen ignorados.

## Configuración en GitHub (una vez, a mano)

1. **Settings > Branches (o Rules)**: proteger `main`: pull request obligatorio, una aprobación, sin push directo y,
   como checks obligatorios, `test`, `docker` y `commits`. No marcar como obligatorio ninguno de **Infra**: solo corre
   cuando cambia `infra/` o un workflow de despliegue, y un pull request que no los toque quedaría esperando para
   siempre. Cuando corre, se exige en la revisión que esté en verde.
2. **Settings > Environments**: crear `dev`, `qa` y `prod`.
   - En los tres, *Deployment branches and tags*: **Selected branches and tags** con una sola regla, la rama
     `main`. El despliegue lo comprueba en `dev`, `qa` y `prod`; la opción *Protected branches* no se acepta.
   - En `qa`, *Required reviewers*: las personas que el equipo decida (**pendiente de decidir**).
   - `prod`: no configurarlo ni habilitarlo sin completar `docs/habilitar-prod.md`.
3. En *Settings > Secrets and variables > Actions*, **del repositorio**:
   - Variables: `AWS_PLAN_ROLE_ARN`, `TF_STATE_BUCKET`, `AWS_TFSTATE_KMS_KEY`, `AWS_ACCOUNT_ID`, `AWS_REGION`.
   - Secreto: `CORREO_ALERTAS` (una sola dirección).
4. **De cada environment** habilitado (`dev`, `qa`): la variable `AWS_ROLE_ARN` (salida `arns_roles_despliegue` del
   bootstrap) y el secreto `CORREO_REMITENTE`.
   - El remitente tiene que ser **distinto en cada entorno**: la identidad de SES es única por cuenta y región, y dos
     estados de Terraform no pueden crear la misma. Una dirección con `+` (`equipo+qa@…`) sirve si el proveedor de
     correo la admite.
5. Si `CORREO_ALERTAS` o `CORREO_REMITENTE` existen como **variables**, crear los secretos y borrar las variables.
6. Cuando todo lo anterior esté listo, variable del repositorio `DESPLIEGUE_ACTIVO=true`. Mientras no exista, una
   fusión a `main` no intenta desplegar.

### Correos en los logs

El repositorio es público: cualquiera con una cuenta de GitHub puede leer los logs de Actions. Por eso:

- Los correos se guardan como secretos, uno por secreto: GitHub oculta el valor completo, no sus partes.
- Lo que imprimen Terraform y las políticas pasa por `scripts/despliegue/ocultar-correos.sh`, que también tapa un
  correo anterior que siga en el estado.
- No es una garantía: un correo transformado (codificado o partido en dos líneas) no se detecta. Un paso nuevo que
  imprima el plan o el estado tiene que pasar por el mismo script.
- Los logs de ejecuciones anteriores no cambian: se borran desde la página de cada ejecución en la pestaña Actions, y
  no se pueden recuperar.
- El workflow antiguo de otra rama sigue leyendo variables: no subir cambios a `development`.

## Aplicar el cambio por primera vez

Si ya hay un `dev` desplegado, seguir `docs/migracion-dev.md`: respaldos, plan revisado y aprobaciones antes de
aplicar nada. No se destruye.

## Costo

Cada entorno encendido consume por hora (ALB, RDS, tareas, endpoints), y la promoción deja encendidos los que
despliega. Destruir un entorno borra sus datos: no forma parte de este flujo ni de la migración, y exige respaldo
verificado y acuerdo previo del equipo.
