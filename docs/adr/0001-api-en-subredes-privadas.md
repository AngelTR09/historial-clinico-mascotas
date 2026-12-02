# ADR 0001. API en subredes privadas con endpoints, sin NAT

- Estado: **propuesto**. El código está preparado y apagado (`api_privada = false`).
- Pendiente de decidir: quién aprueba el costo y cómo se envía el correo.

## Contexto

El diagrama final dibuja ECS Fargate en subredes privadas y sin NAT Gateway. Hoy las tareas tienen IP pública para
llegar a las APIs de AWS. La política de costos del proyecto prohíbe el NAT y `infra/policies/prohibidos.rego` lo
bloquea.

## Decisión propuesta

Pasar las tareas a las subredes privadas sin IP pública y llegar a AWS por endpoints:

| Destino | Camino | Cobro por hora |
|---|---|---|
| S3 (evidencias y capas de la imagen) y DynamoDB | Endpoints gateway, ya existentes | No |
| Secrets Manager y SQS | Endpoints de interfaz, ya existentes | Sí |
| ECR (`ecr.api`, `ecr.dkr`) y CloudWatch Logs (`logs`) | Endpoints de interfaz nuevos | Sí |
| SES | Una de las dos opciones de abajo | Según la opción |
| RDS | Dentro de la VPC | No |

## Correo: dos opciones

1. **Por cola** (`correo_api = "cola"`): la API encola `{ destinatario, plantilla, datos }` en la cola `correo` y lo
   envía la Lambda `notificador`, fuera de la VPC. No agrega endpoints. El código de inicio de sesión tarda unos
   segundos más y, si SES falla, el error ya no llega a la API: queda en la DLQ, que tiene alarma. El mensaje lleva el
   correo y el código; la cola está cifrada y lo guarda 1 hora (24 horas en la DLQ).
2. **Directo con endpoint** (`servicio_endpoint_correo`): requiere que exista un endpoint de interfaz para la **API**
   de SES en `us-east-2`. **No está confirmado.** La documentación de AWS consultada solo describe el endpoint de SMTP
   (<https://docs.aws.amazon.com/ses/latest/dg/send-email-set-up-vpc-endpoints.html>), que no sirve para el SDK.
   Comprobarlo en VPC > Endpoints > Crear endpoint, buscando "email", sin crearlo. Agrega un endpoint más.

La opción 1 está probada y no depende de nada externo: es la recomendada.

## Costo

Cifras aproximadas, sin verificar (USD 0,01 por endpoint, zona y hora; NAT unos USD 33 al mes). **Confirmar
en la calculadora de precios de AWS** antes de aprobar; no incluyen el cobro por GB.

| Configuración (2 zonas, 730 h) | Endpoints de interfaz | USD al mes |
|---|---|---|
| Hoy (API pública) | 2 | ~29 |
| API privada, correo por cola | 5 | ~73 |
| API privada, endpoint de SES | 6 | ~88 |
| NAT Gateway (descartado) | – | ~33 más el tráfico |

La opción sin NAT solo sale más barata si los endpoints no están encendidos todo el mes: 5 cuestan unos USD 0,10 por
hora y por entorno. Destruir un entorno borra sus datos y exige respaldo y acuerdo (`docs/migracion-dev.md`). Se evitan además las IP públicas de las tareas, que AWS cobra aparte.

## Alternativa descartada

NAT Gateway: más barato con todo el mes encendido, pero lo prohíbe la política de costos y abre salida a cualquier
destino de internet.

## Cómo habilitarlo

1. `correo_api = "cola"` en el entorno; desplegar y comprobar que llega el código de inicio de sesión.
2. `api_privada = true` en el entorno; revisar el plan (endpoints nuevos, reglas, servicio modificado, sin destruir RDS).
3. Tras el apply: tareas en `RUNNING`, logs en CloudWatch, `migrar-bd.sh` y `probar-humo.sh` correctos.
4. Empezar por `dev`; promover el cambio a `qa` y `prod` en pull requests posteriores.

Van en dos despliegues: si se cambian a la vez, durante el apply la versión anterior de la API arranca en la red
privada intentando hablar con SES.
