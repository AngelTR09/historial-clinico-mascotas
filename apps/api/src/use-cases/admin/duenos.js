import { desc, eq, sql } from "drizzle-orm";
import { db } from "../../db/client.js";
import { duenos, mascotas } from "../../db/schema.js";
import { ErrorConflicto, ErrorNoEncontrado, ErrorProhibido } from "../../domain/errors.js";

/**
 * Dueños con su número de mascotas. Solo nombre y correo: el documento y el teléfono (RN 5) no salen de
 * la base ni siquiera para un administrador, porque para suspender una cuenta no hacen falta.
 */
export async function listarDuenosAdmin() {
    const filas = await db
        .select({
        id: duenos.id,
        nombres: duenos.nombres,
        apellidos: duenos.apellidos,
        correo: duenos.correo,
        creadoEn: duenos.creadoEn,
        suspendidoEn: duenos.suspendidoEn,
        esAdministrador: duenos.esAdministrador,
        mascotas: sql `count(${mascotas.id})::int`,
    })
        .from(duenos)
        .leftJoin(mascotas, eq(mascotas.idDueno, duenos.id))
        .groupBy(duenos.id)
        .orderBy(desc(duenos.creadoEn))
        .limit(500);
    return filas.map((fila) => ({ ...fila, creadoEn: fila.creadoEn.toISOString(), suspendidoEn: fila.suspendidoEn?.toISOString() ?? null }));
}

/** Suspende o reactiva una cuenta de dueño. Un administrador no se suspende a sí mismo ni a otro administrador. */
export async function cambiarSuspensionDueno(idAdministrador, idDueno, suspendido) {
    const [dueno] = await db.select({ esAdministrador: duenos.esAdministrador }).from(duenos).where(eq(duenos.id, idDueno)).limit(1);
    if (!dueno) {
        throw new ErrorNoEncontrado("El dueño no existe");
    }
    if (suspendido && idDueno === idAdministrador) {
        throw new ErrorConflicto("No puedes suspender tu propia cuenta");
    }
    if (suspendido && dueno.esAdministrador) {
        throw new ErrorProhibido("Una cuenta de administrador no se suspende desde el panel");
    }
    await db.update(duenos).set({ suspendidoEn: suspendido ? new Date() : null }).where(eq(duenos.id, idDueno));
    return { id: idDueno, suspendido };
}
