import { prepararEntornoTrabajador } from "./arranque.js";
import { crearManejadorSqs } from "./lambda-sqs.js";

/**
 * Lambda `ocr` (SQS `ocr`): lee con Textract la evidencia subida a S3 y guarda el resultado en el adjunto.
 * Es el cuerpo de `workers/ocr-worker.js`. Corre en la VPC porque escribe en RDS; llega a Textract por su
 * endpoint de interfaz.
 */
let manejador;

async function construir() {
    await prepararEntornoTrabajador();
    const { config } = await import("../config.js");
    const { AdaptadorOcrTextract } = await import("../adapters/aws/textract-ocr-adapter.js");
    const { registrarTrabajadorOcr } = await import("../workers/ocr-worker.js");
    return crearManejadorSqs({
        registrar: registrarTrabajadorOcr,
        puertos: { ocr: new AdaptadorOcrTextract({ bucket: config.BUCKET_EVIDENCIAS }) },
    });
}

export async function handler(evento) {
    manejador ??= await construir();
    return manejador(evento);
}
