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

- Con `trazado_xray = true` las Lambdas trazan sus invocaciones. Las funciones dentro de la VPC: **comprobar en dev**
  que las trazas llegan.
- **La API en ECS Fargate no traza.** Exigiría un colector como segundo contenedor de la tarea, instrumentar la API
  y, en red privada, un endpoint más. No está hecho.
- Ningún RNF revisado exige trazado distribuido. La opción más simple es quitar X-Ray del diagrama o dibujarlo solo
  sobre las Lambdas. **Pendiente de decidir.**
