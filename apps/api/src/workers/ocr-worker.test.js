import "../env.js";
import { eq } from "drizzle-orm";
import { randomUUID } from "node:crypto";
import { afterEach, describe, expect, it } from "vitest";
import { db } from "../db/client.js";
import { adjuntos } from "../db/schema.js";
import { crearDuenoYMascotaAislados, crearEventoSaludAislado, crearRastreadorFixtures, limpiarFixtures } from "../test-support/fixtures.js";
import { registrarTrabajadorOcr } from "./ocr-worker.js";

const rastreador = crearRastreadorFixtures();
const idsCreados = [];
afterEach(async () => {
    for (const id of idsCreados.splice(0)) {
        await db.delete(adjuntos).where(eq(adjuntos.id, id));
    }
    await limpiarFixtures(rastreador);
});

async function crearAdjunto(estadoOcr = "pendiente") {
    const { idDueno, idMascota } = await crearDuenoYMascotaAislados(rastreador);
    const idEvento = await crearEventoSaludAislado(rastreador, { idMascota, idDueno });
    const [fila] = await db.insert(adjuntos).values({ idEvento, claveS3: `attachments/${idEvento}/a`, mime: "image/png", tamanoBytes: 10, estadoOcr }).returning();
    idsCreados.push(fila.id);
    return fila;
}
function manejadorCon(ocr) {
    let manejador;
    registrarTrabajadorOcr({ ocr, cola: { subscribe: (_tema, fn) => (manejador = fn) } });
    return manejador;
}

describe("trabajador de OCR", () => {
    it("guarda estado, datos y confianza en el adjunto, y una segunda entrega no vuelve a leer el documento", async () => {
        const adjunto = await crearAdjunto();
        let llamadas = 0;
        const manejador = manejadorCon({ extractText: async () => (llamadas++, { status: "procesado", payload: { lineas: ["x"] }, confidence: 0.5 }) });
        const trabajo = { attachmentId: adjunto.id, claveS3: adjunto.claveS3, mime: adjunto.mime };
        await manejador(trabajo);
        await manejador(trabajo);
        const [guardado] = await db.select().from(adjuntos).where(eq(adjuntos.id, adjunto.id));
        expect(guardado).toMatchObject({ estadoOcr: "procesado", datosOcr: { lineas: ["x"] }, confianzaOcr: 0.5 });
        expect(llamadas).toBe(1);
    });

    it("si el OCR falla, propaga el error y el adjunto sigue pendiente para el reintento", async () => {
        const adjunto = await crearAdjunto();
        const manejador = manejadorCon({ extractText: async () => { throw new Error("límite de tasa"); } });
        await expect(manejador({ attachmentId: adjunto.id, claveS3: adjunto.claveS3, mime: adjunto.mime })).rejects.toThrow("límite de tasa");
        const [guardado] = await db.select().from(adjuntos).where(eq(adjuntos.id, adjunto.id));
        expect(guardado.estadoOcr).toBe("pendiente");
    });

    it("un adjunto que ya no existe no llama al OCR", async () => {
        const manejador = manejadorCon({ extractText: async () => { throw new Error("no debe llamarse"); } });
        await expect(manejador({ attachmentId: randomUUID(), claveS3: "k", mime: "image/png" })).resolves.toBeUndefined();
    });
});
