import { z } from "zod";
import { esquemaId, esquemaFechaIso, esquemaTextoNoVacio } from "./primitives.js";
/** Recordatorio (vencimiento de vacuna o desparasitación, o evento programado), tal como lo ve el dueño en su dashboard. */
export const esquemaRecordatorio = z.object({
    idMascota: esquemaId,
    nombreMascota: esquemaTextoNoVacio,
    /** Nombre de lo que vence: la vacuna canónica, "Desparasitación" o el evento programado. */
    vacuna: esquemaTextoNoVacio,
    tipo: z.enum(["vacuna", "desparasitacion", "programado"]).default("vacuna"),
    vencimiento: esquemaFechaIso,
});
