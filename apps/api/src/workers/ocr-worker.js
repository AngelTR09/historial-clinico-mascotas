import { eq } from "drizzle-orm";
import { db } from "../db/client.js";
import { adjuntos } from "../db/schema.js";
/**
 * Consumidor local del tópico 'ocr' (PuertoCola). En la nube, este mismo
 * cuerpo corre como handler de una Lambda disparada por SQS
 * (`workers/ocr`); aquí solo cambia quién lo invoca.
 */
export function registrarTrabajadorOcr(ports) {
    ports.cola.subscribe("ocr", async (trabajo) => {
        // SQS puede entregar dos veces: un adjunto ya resuelto (o borrado) no vuelve a pasar por el OCR, que se cobra.
        const [adjunto] = await db.select({ estadoOcr: adjuntos.estadoOcr }).from(adjuntos).where(eq(adjuntos.id, trabajo.attachmentId)).limit(1);
        if (adjunto?.estadoOcr !== "pendiente") {
            return;
        }
        const resultado = await ports.ocr.extractText({ claveS3: trabajo.claveS3, mime: trabajo.mime });
        await db
            .update(adjuntos)
            .set({
            estadoOcr: resultado.status,
            datosOcr: resultado.payload,
            confianzaOcr: resultado.confidence,
        })
            .where(eq(adjuntos.id, trabajo.attachmentId));
    });
}
