import { describe, expect, it } from "vitest";
import { AdaptadorOcrTextract } from "./textract-ocr-adapter.js";

const documento = { claveS3: "attachments/e1/a1", mime: "image/png" };
function conRespuesta(respuesta, pedidos = []) {
    return new AdaptadorOcrTextract({ bucket: "evidencias", cliente: { send: async (comando) => (pedidos.push(comando.input), respuesta) } });
}
function queFalla(nombre) {
    return new AdaptadorOcrTextract({ bucket: "evidencias", cliente: { send: async () => { throw Object.assign(new Error(nombre), { name: nombre }); } } });
}

describe("AdaptadorOcrTextract (PuertoOcr sobre Textract)", () => {
    it("lee el archivo desde S3 y devuelve las líneas con su confianza media entre 0 y 1", async () => {
        const pedidos = [];
        const adaptador = conRespuesta({ Blocks: [{ BlockType: "PAGE" }, { BlockType: "LINE", Text: "Antirrábica", Confidence: 90 }, { BlockType: "WORD", Text: "Antirrábica", Confidence: 10 }, { BlockType: "LINE", Text: "2026-01-10", Confidence: 70 }] }, pedidos);
        const resultado = await adaptador.extractText(documento);
        expect(pedidos).toEqual([{ Document: { S3Object: { Bucket: "evidencias", Name: "attachments/e1/a1" } } }]);
        expect(resultado).toEqual({ status: "procesado", payload: { motor: "textract", lineas: ["Antirrábica", "2026-01-10"], truncado: false }, confidence: 0.8 });
    });

    it("un documento sin texto queda procesado y sin confianza", async () => {
        expect(await conRespuesta({ Blocks: [] }).extractText(documento)).toMatchObject({ status: "procesado", confidence: null, payload: { lineas: [] } });
    });

    it("recorta un resultado enorme", async () => {
        const Blocks = Array.from({ length: 600 }, (_, i) => ({ BlockType: "LINE", Text: `l${i}`, Confidence: 100 }));
        const resultado = await conRespuesta({ Blocks }).extractText(documento);
        expect(resultado.payload.lineas).toHaveLength(500);
        expect(resultado.payload.truncado).toBe(true);
    });

    it("un tipo no admitido se omite sin llamar a Textract (no se cobra)", async () => {
        const pedidos = [];
        const resultado = await conRespuesta({}, pedidos).extractText({ claveS3: "k", mime: "image/webp" });
        expect(resultado.status).toBe("omitido");
        expect(pedidos).toEqual([]);
    });

    it.each(["UnsupportedDocumentException", "DocumentTooLargeException", "BadDocumentException"])("%s deja el adjunto como fallido, sin reintentos", async (nombre) => {
        expect(await queFalla(nombre).extractText(documento)).toEqual({ status: "fallido", payload: { motor: "textract", motivo: nombre }, confidence: null });
    });

    it.each(["ThrottlingException", "ProvisionedThroughputExceededException", "AccessDeniedException", "InvalidS3ObjectException"])("%s se propaga para que la cola reintente", async (nombre) => {
        await expect(queFalla(nombre).extractText(documento)).rejects.toThrow(nombre);
    });

    it("sin bucket no arranca", () => {
        expect(() => new AdaptadorOcrTextract({ cliente: {} })).toThrow(/BUCKET_EVIDENCIAS/);
    });
});
