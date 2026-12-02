import { esquemaCreacionDueno, esquemaCreacionVeterinario } from "@hcm/shared";
import { and, eq, sql } from "drizzle-orm";
import { randomBytes } from "node:crypto";
import { db } from "../../db/client.js";
import { duenos, veterinarios } from "../../db/schema.js";
import { esViolacionDeUnicidad } from "../../domain/db-errors.js";
import { ErrorConflicto, ErrorNoEncontrado } from "../../domain/errors.js";
import { registrarDueno } from "./register-owner.js";
import { registrarVeterinario } from "./register-vet.js";

const TABLAS = { dueno: duenos, veterinario: veterinarios };
const ALTAS = {
    dueno: { esquema: esquemaCreacionDueno, registrar: async (ports, input, opciones) => (await registrarDueno(ports, input, opciones)).idDueno },
    veterinario: { esquema: esquemaCreacionVeterinario, registrar: async (ports, input, opciones) => (await registrarVeterinario(ports, input, opciones)).veterinario.id },
};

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

/**
 * Alta de quien ya confirmó su correo en Cognito y todavía no tiene cuenta. El correo es el del token, no el que
 * mande el navegador. La cuenta guarda el hash de una contraseña aleatoria que nadie conoce: la contraseña real
 * vive en Cognito, y si se volviera al inicio de sesión local esta cuenta no abriría con ninguna.
 * Repetir la llamada devuelve la misma cuenta.
 */
export async function registrarCuentaCognito(ports, { rol, datos, sub, correo }) {
    const existente = await buscarCuentaPorSub(rol, sub);
    if (existente) {
        return { idCuenta: existente };
    }
    const contrasena = `Aa1!${randomBytes(32).toString("base64url")}`;
    const input = ALTAS[rol].esquema.parse({ ...datos, correo, contrasena });
    return { idCuenta: await ALTAS[rol].registrar(ports, input, { identidadCognito: { sub } }) };
}
