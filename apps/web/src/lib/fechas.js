import { MESES_MAXIMOS_RECORDATORIO_PROGRAMADO, sumarMesesIso } from "@hcm/shared";

/** Topes de los <input type="date">: las mismas reglas que el esquema compartido. */
const aIso = (fecha) => fecha.toISOString().slice(0, 10);
export const HOY = aIso(new Date());
/** El veterinario solo registra atenciones de hoy o de la última semana. */
export const HACE_7_DIAS = aIso(new Date(Date.now() - 7 * 86_400_000));
export const HACE_30_ANIOS = aIso(new Date(Date.now() - 30 * 366 * 86_400_000));
/** El dueño puede fechar un evento hasta un mes adelante (recordatorio), contado desde su fecha local. */
export const MAXIMO_EVENTO = sumarMesesIso(aIso(new Date(Date.now() - new Date().getTimezoneOffset() * 60_000)), MESES_MAXIMOS_RECORDATORIO_PROGRAMADO);
