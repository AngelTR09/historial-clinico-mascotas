# Scripts de despliegue

Lo que hay que hacer después de `terraform apply` para que la aplicación funcione. Los ejecuta el workflow
`.github/workflows/desplegar-entorno.yml` en este orden, una vez por entorno (dev, qa y prod); también se pueden correr a mano con las variables de cada uno.

| Script | Qué hace | Variables | Idempotente |
|---|---|---|---|
| `cargar-secretos.sh` | Carga el valor de los tres secretos de la API (`doc-encryption-key`, `doc-hmac-pepper`, `firma-acceso-vet`). Los valores se generan al vuelo y no se imprimen. | `AWS_REGION` | Sí: **nunca** rota un secreto que ya tiene valor (cambiar la clave de cifrado dejaría ilegibles los datos). |
| `publicar-imagen.sh` | Sube la imagen de la API a ECR. Con `IMAGEN_LOCAL` sube la ya construida; sin ella, construye. | `AWS_REGION`, `REPOSITORIO_ECR`, `ETIQUETA`, `IMAGEN_LOCAL` | Sí: las etiquetas son inmutables, una que ya existe no se vuelve a subir. |
| `registrar-tarea.sh <imagen>` | Registra una revisión de la definición de tarea con esa imagen. Terraform no lo hace: el servicio ignora los cambios de su definición. | `AWS_REGION` | Cada llamada crea una revisión nueva. |
| `migrar-bd.sh <tarea>` | Corre las migraciones y el seed con una tarea efímera de ECS, en la red del servicio (copia también si lleva IP pública). Falla si el código de salida no es 0. | `AWS_REGION`, `CLUSTER`, `SERVICIO` | Sí: las migraciones aplicadas se saltan. |
| `actualizar-lambdas.sh` | Sube el código de las Lambdas desplegadas (Terraform ignora su paquete después de crearlas). | `AWS_REGION`, `FUNCIONES` (por defecto las cuatro de siempre) | Sí |
| `publicar-web.sh` | Compila la web con `VITE_API_URL=/api` (o publica la ya compilada con `WEB_YA_COMPILADA=si`), la sincroniza con el bucket e invalida CloudFront. | `AWS_REGION`, `BUCKET_WEB`, `ID_DISTRIBUCION` | Sí |
| `verificar-proteccion.sh <environment>...` | Antes de desplegar, comprueba que cada environment solo admite la rama `main`, que `qa` y `prod` exigen aprobación y que en `prod` nadie aprueba su propio despliegue. | `GITHUB_REPOSITORY`, `GH_TOKEN` | Sí |
| `revisar-plan.sh <plan.json>` | Antes del apply, detiene el despliegue si el plan destruye o reemplaza recursos con datos. | — | Sí |
| `ocultar-correos.sh <comando>` | Ejecuta el comando y tapa las direcciones de correo de lo que imprime, sin cambiar su código de salida. Lo usan los pasos que muestran planes de Terraform. | — | Sí |
| `probar-humo.sh <dominio>` | Comprueba que la API responde sana por CloudFront y que la web se sirve. | — | Sí |

## Lo que sigue siendo manual

Llega por correo y no se puede automatizar: abrir el enlace de verificación de SES (sin él no salen los códigos de
inicio de sesión) y confirmar la suscripción de alertas de SNS.

## Nombres por entorno

Los recursos llevan el prefijo de su entorno: `hcm` en dev (el que ya tenía), `hcm-qa` y `hcm-prod`. El workflow toma el prefijo
de la salida `prefijo_recursos` de Terraform y se lo pasa a los scripts como `PREFIJO_SECRETOS`, `PREFIJO_FUNCIONES` y
`FAMILIA_TAREA`. Al correrlos a mano hay que exportar esas tres variables: sin ellas usan `hcm`, los de dev.

## Pruebas

`bash scripts/despliegue/tests/run.sh` prueba cada script con un `aws`, `docker`, `pnpm` y `curl` falsos que registran lo
que reciben; no toca AWS. Comprueba, entre otras cosas, que un secreto existente no se rota, que la definición de tarea
nueva solo cambia la imagen y no lleva campos que la API rechaza, y que una migración con código de salida distinto
de 0 detiene el despliegue. CI las corre junto con `shellcheck` en cada pull request.

## Permisos que usan

Todos caben en la política del rol de despliegue de cada entorno (`lab09-github-actions-<entorno>-terraform`): Secrets Manager, ECR, ECS
(con `iam:PassRole` a los roles de su prefijo), Lambda, S3 (buckets del proyecto), CloudFront y CloudWatch Logs, siempre en
la región del laboratorio.
