import { and, eq, sql } from "drizzle-orm";
import { db } from "../../db/client.js";
import { duenos, veterinarios } from "../../db/schema.js";
import { esViolacionDeUnicidad } from "../../domain/db-errors.js";
import { ErrorConflicto, ErrorNoEncontrado } from "../../domain/errors.js";

const TABLAS = { dueno: duenos, veterinario: veterinarios };

/** Id de la cuenta (dueño o veterinario) vinculada a ese usuario de Cognito, o `null`. */
export async function buscarCuentaPorSub(rol, sub) {
    const tabla = TABLAS[rol];
    const [cuenta] = await db.select({ id: tabla.id }).from(tabla).where(eq(tabla.cognitoSub, sub)).limit(1);
    return cuenta?.id ?? null;
}

/**
 * Vincula un usuario de Cognito con la cuenta que ya existe en el sistema. Solo se llama con una identidad que
 * el adaptador verificó (firma, emisor y correo comprobado por Cognito). La cuenta tiene que ser de inicio de
 * sesión y haber verificado ese correo aquí: así nadie se apropia de una cuenta creada con un correo ajeno.
 * Es idempotente; una cuenta vinculada a otro usuario no se reasigna.
 */
export async function vincularCuentaCognito({ rol, sub, correo }) {
    const tabla = TABLAS[rol];
    const [cuenta] = await db
        .select({ id: tabla.id, cognitoSub: tabla.cognitoSub })
        .from(tabla)
        .where(and(sql `lower(${tabla.correo}) = ${correo.toLowerCase()}`, sql `${tabla.contrasenaHash} IS NOT NULL`, sql `${tabla.correoVerificadoEn} IS NOT NULL`))
        .limit(1);
    if (!cuenta) {
        throw new ErrorNoEncontrado("No hay una cuenta verificada con ese correo para este rol");
    }
    if (cuenta.cognitoSub === sub) {
        return { idCuenta: cuenta.id };
    }
    try {
        const actualizadas = await db
            .update(tabla)
            .set({ cognitoSub: sub })
            .where(and(eq(tabla.id, cuenta.id), sql `${tabla.cognitoSub} IS NULL`))
            .returning({ id: tabla.id });
        if (actualizadas.length === 0) {
            throw new ErrorConflicto("Esta cuenta ya está vinculada a otro usuario");
        }
    }
    catch (error) {
        if (esViolacionDeUnicidad(error)) {
            throw new ErrorConflicto("Este usuario ya está vinculado a otra cuenta");
        }
        throw error;
    }
    return { idCuenta: cuenta.id };
}
