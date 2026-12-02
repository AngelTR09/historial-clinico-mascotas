# OCR y carga masiva (segundo incremento)

Los dos están **apagados** en `dev`, `qa` y `prod`: en el diagrama del PMV van en gris. Cada uno se enciende por
entorno en `infra/envs/<entorno>/variables.tf`, mediante pull request.

| | OCR | Carga masiva |
|---|---|---|
| Variable | `ocr_habilitado` | `carga_masiva_habilitada` |
| Cola y DLQ | `ocr` | `carga-masiva` |
| Lambda | `ocr` (en la VPC) | `carga-masiva` (en la VPC) |
| Recursos extra | Endpoint de interfaz de Textract | Consumo de la cola `correo` por el notificador |
| Apagado | El adjunto queda `omitido` y no se encola | `POST /pets/bulk` responde 503 |

## OCR

- `DetectDocumentText` síncrono: JPEG, PNG, TIFF y PDF de **una** página. Otros tipos quedan `omitido`; un PDF de
  varias páginas queda `fallido`. Leer documentos de varias páginas exige la API asíncrona de Textract y no está hecho.
- Cuota diaria por dueño (`CUOTA_OCR_DIARIA_POR_DUENO`): superada, la evidencia se guarda y queda `omitido`.
- Si Textract falla de forma repetida, el mensaje llega a la DLQ (con alarma) y el adjunto sigue `pendiente`.
- Costo, aproximado y **por confirmar**: unos USD 1,50 por cada 1000 páginas, más el endpoint de Textract (unos
  USD 0,01 por hora y zona).

## Carga masiva

- Un mensaje por lote (hasta 100 mascotas). Cada mascota se crea por separado; repetir el mensaje no las duplica.
- El correo de resultado sale por la cola `correo`; puede llegar repetido si el lote se reintenta.
- SLO: un lote de 100 en menos de 60 s. Una prueba comprueba el trabajador con PostgreSQL local (menos de 1 s);
  **falta medirlo en AWS**, donde pesan el arranque de la Lambda, la VPC y RDS. La función tiene 120 s.

## Antes de encenderlos

1. Aprobar el costo y que el alcance los incluya (el documento de alcance del PMV los deja fuera).
2. Encender en `dev`, comprobar (subir una evidencia; enviar un lote), y promover.
