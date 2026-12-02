# ADR 0004. CloudTrail y X-Ray

- Estado: **propuesto**. Preparado y apagado (`habilitar_cloudtrail = false`, `trazado_xray = false`).

## Alcance

El documento de alcance del PMV (`ALCANCE-PMV`, fuera de este repositorio) deja CloudTrail y X-Ray **fuera**. Mientras no cambie, en el diagrama del PMV
van en gris, como la cadena de OCR.

## CloudTrail

- Un solo trail para la cuenta, creado por el **bootstrap** (módulo `auditoria`): dev, qa y prod comparten cuenta y
  tres trails repetirían los mismos eventos y cobrarían por las copias.
- Multirregión, con validación de integridad, en un bucket privado y versionado que guarda 365 días.
- Usa una clave KMS propia, no la clave de datos: las claves de datos son de cada entorno y se destruyen con él.
- Costo: la primera copia de los eventos de administración no cobra; sí el almacenamiento en S3 y la clave (unos
  USD 1 al mes). **Por confirmar** en la calculadora.
- Para encenderlo: `habilitar_cloudtrail = true` en el `terraform.tfvars` del bootstrap y aplicar. Si la cuenta ya
  tiene un trail (`aws cloudtrail describe-trails`), el nuevo es una segunda copia y cobra.

## X-Ray

Dos interruptores independientes, los dos apagados.

| | Lambdas (`trazado_xray`) | API en ECS (`trazado_api`) |
|---|---|---|
| Qué traza | Cada invocación | Cada solicitud: método, plantilla de la ruta y estado |
| Cómo | Trazado activo de Lambda | La API envía por OTLP a un colector (AWS Distro for OpenTelemetry) en la misma tarea |
| Permisos | `xray:PutTraceSegments`, `xray:PutTelemetryRecords` | Los mismos, en el rol de la tarea |
| Red privada | Lo envía el servicio Lambda: comprobar en dev | Endpoint de interfaz `xray` (lo crea Terraform) |

- Las trazas de la API **no** llevan la URL, las cabeceras, el cuerpo ni la IP: la ficha pública tiene el token del
  QR en la URL (RN 5).
- No se trazan `/health` ni `/metrics`, ni las consultas a la base o las llamadas a AWS. La traza de la API y la de
  la Lambda que consume su mensaje no se enlazan.
- `muestreo_trazas` (0,1 por defecto) controla el volumen y el costo.
- El colector no es esencial: si falla, la API sigue atendiendo. Comparte la CPU y la memoria de la tarea
  (256 unidades y 512 MiB por defecto): **medir en dev** y subirlas si hace falta.

### Antes de encender `trazado_api`

1. Elegir la versión del colector y ponerla en `imagen_colector` (no se acepta `latest`). No está elegida.
2. Con `api_privada = true`: crear un repositorio privado de ECR y copiar la imagen, porque sin NAT no se llega al
   registro público. El repositorio no lo crea este código.
3. Aplicar y desplegar la API (el servicio toma la definición de tarea nueva en el despliegue).
4. Comprobar que aparecen trazas y revisar el log `colector` del grupo `/ecs/<prefijo>-api`.

**Sin probar:** el colector no se ha ejecutado con esta configuración ni contra X-Ray, incluido su sistema de
archivos de solo lectura. En local se comprobó el envío por OTLP contra un servidor de prueba.

Ningún RNF revisado exige trazado distribuido y el alcance del PMV lo deja fuera: encenderlo es una decisión
pendiente del equipo.
