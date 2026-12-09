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
        esAdministradorGeneral: duenos.esAdministradorGeneral,
        mascotas: sql `count(${mascotas.id})::int`,
    })
        .from(duenos)
        .leftJoin(mascotas, eq(mascotas.idDueno, duenos.id))
        .groupBy(duenos.id)
        .orderBy(desc(duenos.creadoEn))
        .limit(500);
    return filas.map((fila) => ({ ...fila, creadoEn: fila.creadoEn.toISOString(), suspendidoEn: fila.suspendidoEn?.toISOString() ?? null }));
}

/**
 * Suspende o reactiva una cuenta de dueño. Nadie se suspende a sí mismo, y el administrador general no se
 * suspende nunca. Las cuentas de otros administradores solo las suspende el administrador general.
 */
export async function cambiarSuspensionDueno(actor, idDueno, suspendido) {
    const [dueno] = await db.select({ esAdministrador: duenos.esAdministrador, esAdministradorGeneral: duenos.esAdministradorGeneral }).from(duenos).where(eq(duenos.id, idDueno)).limit(1);
    if (!dueno) {
        throw new ErrorNoEncontrado("El dueño no existe");
    }
    if (suspendido && idDueno === actor.id) {
        throw new ErrorConflicto("No puedes suspender tu propia cuenta");
    }
    if (suspendido && dueno.esAdministradorGeneral) {
        throw new ErrorProhibido("La cuenta del administrador general no se suspende");
    }
    if (dueno.esAdministrador && !actor.general) {
        throw new ErrorProhibido("Solo el administrador general puede suspender o reactivar a otro administrador");
    }
    await db.update(duenos).set({ suspendidoEn: suspendido ? new Date() : null }).where(eq(duenos.id, idDueno));
    return { id: idDueno, suspendido };
}

/**
 * Nombra administrador a un dueño, o le quita el cargo. Solo lo llama el administrador general. No cambia el
 * suyo ni el de otro general, y no se nombra a una cuenta suspendida (primero se reactiva).
 */
export async function cambiarAdministrador(idGeneral, idDueno, administrador) {
    const [dueno] = await db.select({ esAdministrador: duenos.esAdministrador, esAdministradorGeneral: duenos.esAdministradorGeneral, suspendidoEn: duenos.suspendidoEn }).from(duenos).where(eq(duenos.id, idDueno)).limit(1);
    if (!dueno) {
        throw new ErrorNoEncontrado("El dueño no existe");
    }
    if (idDueno === idGeneral || dueno.esAdministradorGeneral) {
        throw new ErrorConflicto("El cargo del administrador general no se cambia desde el panel");
    }
    if (administrador && dueno.suspendidoEn) {
        throw new ErrorConflicto("La cuenta está suspendida: reactívala antes de nombrarla administradora");
    }
    await db.update(duenos).set({ esAdministrador: administrador }).where(eq(duenos.id, idDueno));
    return { id: idDueno, administrador };
}
