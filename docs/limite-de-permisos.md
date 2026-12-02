# Límite de permisos de los roles (apagado)

Sin límite, el rol de despliegue puede crear dentro de su prefijo un rol, escribirle cualquier política y ejecutar
código con él: un workflow comprometido obtendría más permisos que los suyos. Un *permissions boundary* obligatorio
lo cierra: el rol de despliegue solo puede crear o modificar roles que lo lleven, y el límite no incluye IAM, STS ni
servicios ajenos al stack.

## Qué cambia al encenderlo

| | Apagado (por defecto) | Encendido |
|---|---|---|
| `usar_limite_permisos` (bootstrap) | `false`: el plan no cambia | Crea la política `hcm-limite-permisos` |
| Rol de despliegue | Como hasta ahora | Crear o escribir roles exige el límite; no puede quitarlo ni tocar los roles de GitHub |
| `nombre_limite_permisos` (cada entorno) | `""`: roles sin límite | `"hcm-limite-permisos"`: los roles de la API, las Lambdas y AWS Backup lo llevan |

## Orden obligatorio, entorno por entorno

1. En `infra/envs/bootstrap/terraform.tfvars`, `usar_limite_permisos = true`. Revisar el plan y aplicarlo con
   credenciales de administrador. **Desde aquí el despliegue de un entorno sin el paso 2 falla** al cambiar un rol o
   sus políticas: hacer los dos pasos seguidos.
2. Pull request que ponga `nombre_limite_permisos = "hcm-limite-permisos"` en `infra/envs/<entorno>/variables.tf`.
   Revisar el plan: solo deben cambiar los roles (se les agrega el límite), sin reemplazos.
3. Comprobar en ese entorno: la API arranca, cada Lambda procesa un mensaje y el respaldo diario termina.

Para apagarlo: primero los entornos (`""`, aplicado por un administrador, porque el rol de despliegue no puede quitar
el límite) y después el bootstrap.

## Al agregar permisos a un rol

Hay que agregarlos también a la política `hcm-limite-permisos` (módulo `github-oidc`) y volver a aplicar el
bootstrap. `scripts/despliegue/tests/run.sh` falla si un rol pide una acción que el límite no incluye.

## Sin comprobar

Nada se ha aplicado en AWS. No se ha verificado que las políticas administradas que usan los roles (ejecución de
ECS, Lambda en VPC y AWS Backup) funcionen completas bajo este límite, en particular la **restauración** de un
respaldo. Probarlo en `dev` antes de promoverlo.
