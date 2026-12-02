/**
 * Trazado distribuido de la API (RNF de observabilidad, bloque E): con `TRAZADO_ENABLED=true` cada solicitud
 * produce un span que se envía por OTLP a un colector junto a la API (en ECS, el contenedor de AWS Distro for
 * OpenTelemetry), que lo entrega a X-Ray. Apagado no se carga ninguna librería de envío.
 */
export async function iniciarTrazado({ habilitado, destino, muestreo, servicio }) {
    if (!habilitado) return null;
    const [{ BasicTracerProvider, BatchSpanProcessor, TraceIdRatioBasedSampler }, { OTLPTraceExporter }, { AWSXRayIdGenerator }, { resourceFromAttributes }] = await Promise.all([
        import("@opentelemetry/sdk-trace-base"),
        import("@opentelemetry/exporter-trace-otlp-http"),
        import("@opentelemetry/id-generator-aws-xray"),
        import("@opentelemetry/resources"),
    ]);
    const proveedor = new BasicTracerProvider({
        resource: resourceFromAttributes({ "service.name": servicio }),
        sampler: new TraceIdRatioBasedSampler(muestreo),
        // X-Ray exige que el id de traza empiece con la hora.
        idGenerator: new AWSXRayIdGenerator(),
        // Se envía por lotes y fuera de la solicitud: un colector caído no la retrasa ni la hace fallar.
        spanProcessors: [new BatchSpanProcessor(new OTLPTraceExporter({ url: destino, timeoutMillis: 2000 }))],
    });
    return {
        trazador: proveedor.getTracer("hcm-api"),
        /** Envía lo pendiente antes de que el proceso termine. */
        cerrar: () => proveedor.shutdown(),
    };
}
