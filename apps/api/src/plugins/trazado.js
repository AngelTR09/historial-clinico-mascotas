import { SpanKind, SpanStatusCode } from "@opentelemetry/api";

// Las sondas del balanceador y de Prometheus llegan cada pocos segundos y no dicen nada: no se trazan.
const SIN_TRAZA = new Set(["/health", "/metrics"]);

/**
 * Un span por solicitud con el método, la plantilla de la ruta y el estado. A propósito no lleva la URL, las
 * cabeceras, el cuerpo ni la IP: la ficha pública pone en la URL el token del QR de la mascota (RN 5).
 */
export function registrarTrazado(app, { trazador }) {
    app.decorateRequest("tramo", null);
    app.addHook("onRequest", async (request) => {
        const ruta = request.routeOptions?.url;
        if (SIN_TRAZA.has(ruta)) return;
        request.tramo = trazador.startSpan(`${request.method} ${ruta ?? "ruta desconocida"}`, {
            kind: SpanKind.SERVER,
            attributes: { "http.request.method": request.method, ...(ruta ? { "http.route": ruta } : {}) },
        });
    });
    function terminar(request, estado) {
        const tramo = request.tramo;
        if (!tramo) return;
        request.tramo = null;
        if (estado !== undefined) tramo.setAttribute("http.response.status_code", estado);
        // Solo los fallos del servidor: un 4xx es una respuesta correcta a una solicitud que no lo era.
        if (estado >= 500) tramo.setStatus({ code: SpanStatusCode.ERROR });
        tramo.end();
    }
    app.addHook("onResponse", async (request, reply) => terminar(request, reply.statusCode));
    app.addHook("onRequestAbort", async (request) => terminar(request));
}
