import { asc, eq, sql } from "drizzle-orm";
import { db } from "../../db/client.js";
import { veterinarios } from "../../db/schema.js";
import { ErrorNoEncontrado } from "../../domain/errors.js";

const COLUMNAS = {
    id: veterinarios.id,
    pais: veterinarios.pais,
    autoridadEmisora: veterinarios.autoridadEmisora,
    numeroLicencia: veterinarios.numeroLicencia,
    identificadorFiscal: veterinarios.identificadorFiscal,
    razonSocial: veterinarios.razonSocial,
    correo: veterinarios.correo,
    estado: veterinarios.estado,
    verificadoEn: veterinarios.verificadoEn,
};

/** Cuentas profesionales, las pendientes primero. Sin filtro devuelve todas. */
export async function listarVeterinariosAdmin(estado) {
    const consulta = db.select(COLUMNAS).from(veterinarios);
    const filtrada = estado ? consulta.where(eq(veterinarios.estado, estado)) : consulta;
    const filas = await filtrada
        .orderBy(sql`(${veterinarios.estado} = 'pendiente') DESC`, asc(veterinarios.pais), asc(veterinarios.numeroLicencia))
        .limit(500);
    return filas.map((fila) => ({ ...fila, verificadoEn: fila.verificadoEn?.toISOString() ?? null }));
}

/**
 * Aprueba o rechaza una cuenta profesional. Rechazar una ya aprobada la revoca al instante: el veterinario
 * deja de poder abrir expedientes y registrar eventos (cada operación vuelve a comprobar que siga aprobado).
 */
export async function cambiarEstadoVeterinario(id, estado) {
    const [actualizado] = await db
        .update(veterinarios)
        .set({ estado, verificadoEn: estado === "aprobado" ? new Date() : null })
        .where(eq(veterinarios.id, id))
        .returning(COLUMNAS);
    if (!actualizado) {
        throw new ErrorNoEncontrado("El veterinario no existe");
    }
    return { ...actualizado, verificadoEn: actualizado.verificadoEn?.toISOString() ?? null };
}

