import "./env.js";
import { createServer } from "node:http";
import { InMemorySpanExporter, BasicTracerProvider, SimpleSpanProcessor } from "@opentelemetry/sdk-trace-base";
import { afterEach, describe, expect, it } from "vitest";
import { buildApp } from "./app.js";
import { construirPuertosLocales } from "./container.js";
import { esquemaEntorno } from "./config.js";
import { iniciarTrazado } from "./tracing.js";

const abiertos = [];
afterEach(async () => {
    for (const cerrar of abiertos.splice(0).reverse()) await cerrar();
});

async function montar(opciones) {
    const app = await buildApp(construirPuertosLocales(), opciones);
    abiertos.push(() => app.close());
    return app;
}
function enMemoria() {
    const exportador = new InMemorySpanExporter();
    const proveedor = new BasicTracerProvider({ spanProcessors: [new SimpleSpanProcessor(exportador)] });
    abiertos.push(() => proveedor.shutdown());
    return { trazador: proveedor.getTracer("prueba"), spans: () => exportador.getFinishedSpans() };
}
async function colectorFalso() {
    const recibidos = [];
    const servidor = createServer((peticion, respuesta) => {
        let cuerpo = "";
        peticion.on("data", (parte) => (cuerpo += parte));
        peticion.on("end", () => {
            recibidos.push({ ruta: peticion.url, cuerpo });
            respuesta.writeHead(200, { "content-type": "application/json" }).end("{}");
        });
    });
    await new Promise((listo) => servidor.listen(0, "127.0.0.1", listo));
    abiertos.push(() => new Promise((listo) => servidor.close(listo)));
    return { destino: `http://127.0.0.1:${servidor.address().port}/v1/traces`, recibidos };
}
const ajustes = (cambios) => ({ habilitado: true, muestreo: 1, servicio: "hcm-api-prueba", ...cambios });

describe("trazado de la API", () => {
    it("apagado (por defecto) no crea nada", async () => {
        expect(await iniciarTrazado({ habilitado: false })).toBeNull();
        const datos = esquemaEntorno.parse({ ...process.env, TRAZADO_ENABLED: undefined, TRAZADO_MUESTREO: undefined });
        expect(datos).toMatchObject({ TRAZADO_ENABLED: false, TRAZADO_MUESTREO: 0.1 });
        expect(esquemaEntorno.safeParse({ ...process.env, TRAZADO_MUESTREO: "2" }).success).toBe(false);
    });

    it("el span lleva la plantilla de la ruta y nunca el token del QR, la consulta ni las cabeceras", async () => {
        const { trazador, spans } = enMemoria();
        const app = await montar({ trazador });
        await app.inject({ method: "GET", url: "/public/pets/token-secreto-del-qr?correo=ana@example.com", headers: { authorization: "Bearer credencial-secreta" } });
        expect(spans()).toHaveLength(1);
        const [span] = spans();
        expect(span.name).toBe("GET /public/pets/:tokenQr");
        expect(span.attributes).toEqual({ "http.request.method": "GET", "http.route": "/public/pets/:tokenQr", "http.response.status_code": expect.any(Number) });
        expect(JSON.stringify([span.name, span.attributes, span.events])).not.toMatch(/secreto|example\.com|credencial/);
    });

    it("una ruta que no existe no copia la URL, y la sonda de salud no se traza", async () => {
        const { trazador, spans } = enMemoria();
        const app = await montar({ trazador });
        await app.inject({ method: "GET", url: "/health" });
        await app.inject({ method: "GET", url: "/no-existe/dato-privado" });
        expect(spans().map((span) => span.name)).toEqual(["GET ruta desconocida"]);
        expect(spans()[0].attributes["http.response.status_code"]).toBe(404);
    });

    it("marca como error solo los fallos del servidor", async () => {
        const { trazador, spans } = enMemoria();
        const app = await buildApp(construirPuertosLocales(), { trazador });
        abiertos.push(() => app.close());
        app.get("/falla-de-prueba", async () => {
            throw new Error("boom");
        });
        await app.inject({ method: "GET", url: "/falla-de-prueba" });
        await app.inject({ method: "GET", url: "/owners/me" });
        expect(spans().map((span) => [span.attributes["http.response.status_code"], span.status.code])).toEqual([[500, 2], [401, 0]]);
    });

    it("envía por OTLP al colector, con el nombre del servicio y un id de traza que X-Ray acepta", async () => {
        const colector = await colectorFalso();
        const trazado = await iniciarTrazado(ajustes({ destino: colector.destino }));
        const app = await montar({ trazador: trazado.trazador });
        const antes = Math.floor(Date.now() / 1000) - 5;
        await app.inject({ method: "GET", url: "/owners/me" });
        await trazado.cerrar();

        expect(colector.recibidos).toHaveLength(1);
        expect(colector.recibidos[0].ruta).toBe("/v1/traces");
        const lote = JSON.parse(colector.recibidos[0].cuerpo).resourceSpans[0];
        expect(lote.resource.attributes).toContainEqual({ key: "service.name", value: { stringValue: "hcm-api-prueba" } });
        const [span] = lote.scopeSpans[0].spans;
        expect(span.name).toBe("GET /owners/me");
        const hora = parseInt(span.traceId.slice(0, 8), 16);
        expect(hora).toBeGreaterThanOrEqual(antes);
        expect(hora).toBeLessThanOrEqual(antes + 60);
    });

    it("con el colector caído la solicitud responde igual y el cierre no lanza", async () => {
        const trazado = await iniciarTrazado(ajustes({ destino: "http://127.0.0.1:9/v1/traces" }));
        const app = await montar({ trazador: trazado.trazador });
        const respuesta = await app.inject({ method: "GET", url: "/owners/me" });
        expect(respuesta.statusCode).toBe(401);
        await trazado.cerrar().catch(() => {});
    });

    it("con muestreo 0 no envía nada", async () => {
        const colector = await colectorFalso();
        const trazado = await iniciarTrazado(ajustes({ destino: colector.destino, muestreo: 0 }));
        const app = await montar({ trazador: trazado.trazador });
        await app.inject({ method: "GET", url: "/owners/me" });
        await trazado.cerrar();
        expect(colector.recibidos).toEqual([]);
    });
});
