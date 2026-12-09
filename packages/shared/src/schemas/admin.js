import { z } from "zod";
import { estadoVeterinarioSchema } from "./vet.js";
import { esquemaId } from "./primitives.js";

/** Panel de administración: lo que un administrador puede pedir y cambiar. */
export const esquemaFiltroVeterinariosAdmin = z.object({ estado: estadoVeterinarioSchema.optional() });
/** Un veterinario pasa a `aprobado` o a `rechazado` (revocar una cuenta aprobada es rechazarla). */
export const esquemaCambioEstadoVeterinario = z.object({ estado: z.enum(["aprobado", "rechazado"]) });
export const esquemaCambioSuspension = z.object({ suspendido: z.boolean() });
export const esquemaIdAdmin = z.object({ id: esquemaId });
/** Nombrar a un dueño administrador o quitarle el cargo: solo lo hace el administrador general. */
export const esquemaCambioAdministrador = z.object({ administrador: z.boolean() });
