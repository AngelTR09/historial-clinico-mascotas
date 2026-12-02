import { prepararEntornoTrabajador } from "./arranque.js";
import { crearManejadorSqs } from "./lambda-sqs.js";

/**
 * Lambda `carga-masiva` (SQS `carga-masiva`): crea las mascotas de un lote de albergue. Es el cuerpo de
 * `workers/bulk-pet-upload-worker.js`. Corre en la VPC (escribe en RDS), así que no llega a SES: el correo
 * de resultado lo encola para el notificador.
 */
let manejador;

async function construir() {
    await prepararEntornoTrabajador();
    const { config } = await import("../config.js");
    const { AdaptadorColaSqs } = await import("../adapters/aws/sqs-queue-adapter.js");
    const { AdaptadorNotificacionCola } = await import("../adapters/aws/queue-notify-adapter.js");
    const { TEMA_CORREO, TEMA_PROYECTOR } = await import("../domain/temas-cola.js");
    const { registrarTrabajadorCargaMasivaMascotas } = await import("../workers/bulk-pet-upload-worker.js");
    const cola = new AdaptadorColaSqs({ urls: { [TEMA_PROYECTOR]: config.URL_COLA_PROYECCION, [TEMA_CORREO]: config.URL_COLA_CORREO } });
    return crearManejadorSqs({
        registrar: registrarTrabajadorCargaMasivaMascotas,
        puertos: { cola, notificacion: new AdaptadorNotificacionCola({ cola }) },
    });
}

export async function handler(evento) {
    manejador ??= await construir();
    return manejador(evento);
}
