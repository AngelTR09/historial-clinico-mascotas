import { not, sql } from "drizzle-orm";
import { eventosSalud } from "../../db/schema.js";

/** La misma regla que `esEventoProgramado` de `@hcm/shared`, en SQL: lo que sí ya ocurrió. */
export function yaOcurrido() {
    return sql `(${eventosSalud.nivelConfianza} = 'verificado' OR ${eventosSalud.fechaEvento} <= (${eventosSalud.creadoEn} AT TIME ZONE 'America/Lima')::date)`;
}

/** Los recordatorios que el dueño programó. */
export function programado() {
    return not(yaOcurrido());
}
