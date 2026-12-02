import "./env.js";
import { buildApp } from "./app.js";
import { config } from "./config.js";
import { construirPuertos } from "./container.js";
import { registrarTrabajadorCargaMasivaMascotas } from "./workers/bulk-pet-upload-worker.js";
import { registrarTrabajadorNormalizador } from "./workers/normalizer-worker.js";
import { registrarTrabajadorOcr } from "./workers/ocr-worker.js";
import { registrarTrabajadorProyector } from "./workers/projector-worker.js";
import { iniciarTrazado } from "./tracing.js";
// En AWS `subscribe` no hace nada: los workers corren como Lambdas, no en este proceso.
const ports = await construirPuertos();
registrarTrabajadorOcr(ports);
registrarTrabajadorNormalizador(ports);
registrarTrabajadorProyector(ports);
registrarTrabajadorCargaMasivaMascotas(ports);
const trazado = await iniciarTrazado({ habilitado: config.TRAZADO_ENABLED, destino: config.TRAZADO_DESTINO, muestreo: config.TRAZADO_MUESTREO, servicio: config.TRAZADO_SERVICIO });
const app = await buildApp(ports, { trazador: trazado?.trazador });
// Con el trazado encendido, al detenerse la tarea se envían las trazas pendientes antes de salir.
if (trazado) {
    for (const senal of ["SIGTERM", "SIGINT"]) {
        process.once(senal, async () => {
            await app.close();
            await trazado.cerrar().catch((error) => app.log.error(error));
            process.exit(0);
        });
    }
}
await app.listen({ port: config.PORT, host: "0.0.0.0" });
