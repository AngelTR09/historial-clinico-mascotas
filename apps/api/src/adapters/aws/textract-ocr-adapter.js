import { DetectDocumentTextCommand, TextractClient } from "@aws-sdk/client-textract";

// DetectDocumentText síncrono: imágenes JPEG, PNG y TIFF, y PDF de una sola página.
const MIMES_ADMITIDOS = new Set(["image/jpeg", "image/png", "image/tiff", "application/pdf"]);
// El archivo no se puede leer como documento: repetir la llamada daría lo mismo (y se cobraría otra vez).
const ERRORES_DEL_DOCUMENTO = new Set(["UnsupportedDocumentException", "DocumentTooLargeException", "BadDocumentException"]);
const MAXIMO_LINEAS = 500;
// Leer un documento tarda más que escribir en una cola; tres intentos caben en el tiempo de la Lambda (60 s).
const OPCIONES_TEXTRACT = { maxAttempts: 3, requestHandler: { connectionTimeout: 2000, requestTimeout: 15_000, throwOnRequestTimeout: true } };

const sinResultado = (status, motivo) => ({ status, payload: { motor: "textract", motivo }, confidence: null });

/**
 * Implementación AWS de `PuertoOcr` sobre Amazon Textract. Textract lee el archivo directamente de S3, con
 * los permisos de quien llama.
 *
 * Un tipo no admitido queda `omitido` y un documento que Textract rechaza queda `fallido`. Cualquier otro
 * error (límite de tasa, permisos, red) se propaga: la cola reintenta y, si persiste, el mensaje llega a la DLQ.
 */
export class AdaptadorOcrTextract {
    bucket;
    cliente;
    constructor({ bucket, cliente = new TextractClient(OPCIONES_TEXTRACT) }) {
        if (!bucket) {
            throw new Error("AdaptadorOcrTextract necesita el bucket de evidencias (BUCKET_EVIDENCIAS)");
        }
        this.bucket = bucket;
        this.cliente = cliente;
    }
    async extractText({ claveS3, mime }) {
        if (!MIMES_ADMITIDOS.has(mime)) {
            return sinResultado("omitido", "tipo de archivo no admitido");
        }
        let respuesta;
        try {
            respuesta = await this.cliente.send(new DetectDocumentTextCommand({ Document: { S3Object: { Bucket: this.bucket, Name: claveS3 } } }));
        }
        catch (error) {
            if (ERRORES_DEL_DOCUMENTO.has(error.name)) {
                return sinResultado("fallido", error.name);
            }
            throw error;
        }
        const lineas = (respuesta.Blocks ?? []).filter((bloque) => bloque.BlockType === "LINE" && bloque.Text);
        const confianza = lineas.length ? lineas.reduce((suma, linea) => suma + (linea.Confidence ?? 0), 0) / lineas.length / 100 : null;
        return {
            status: "procesado",
            payload: { motor: "textract", lineas: lineas.slice(0, MAXIMO_LINEAS).map((linea) => linea.Text), truncado: lineas.length > MAXIMO_LINEAS },
            confidence: confianza,
        };
    }
}
