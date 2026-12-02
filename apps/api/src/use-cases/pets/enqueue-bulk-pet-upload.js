import { randomUUID } from "node:crypto";
import { config } from "../../config.js";
import { ErrorServicioNoDisponible } from "../../domain/errors.js";

/**
 * RF/RNF: carga masiva de albergue, hasta 100 expedientes en <60 s, sin
 * bloquear al resto (sección 10/12). El encolado es instantáneo: la
 * creación real de cada mascota ocurre después, en
 * `bulk-pet-upload-worker`, así que esta función nunca espera a que
 * ninguna mascota exista todavía.
 *
 * Responde que quedó encolada solo si la cola la aceptó. En AWS, con la carga masiva apagada
 * (`CARGA_MASIVA_ENABLED=false`) se rechaza: aceptarla y descartarla dejaría al albergue creyendo que
 * sus mascotas se van a crear. `idTrabajo` permite reintentar el lote sin duplicarlas.
 */
export async function encolarCargaMasivaMascotas(ports, idDueno, input, { disponible = config.PROVEEDOR !== "aws" || config.CARGA_MASIVA_ENABLED } = {}) {
    if (!disponible) {
        throw new ErrorServicioNoDisponible("La carga masiva todavía no está disponible. Registra las mascotas una por una");
    }
    const trabajo = { idTrabajo: randomUUID(), idDueno: idDueno, mascotas: input.mascotas };
    await ports.cola.enqueue("bulk-pet-upload", trabajo);
    return { encolados: input.mascotas.length };
}
