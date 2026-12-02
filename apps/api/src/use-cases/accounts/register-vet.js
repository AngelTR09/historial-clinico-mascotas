import { and, eq, sql } from "drizzle-orm";
import { randomUUID } from "node:crypto";
import { hashContrasena } from "../../crypto/password.js";
import { db } from "../../db/client.js";
import { veterinarios } from "../../db/schema.js";
import { esViolacionDeUnicidad } from "../../domain/db-errors.js";
import { ErrorConflicto } from "../../domain/errors.js";
import { emitirCodigoVerificacion } from "./account-auth.js";
import { activarConIdentidad } from "./activate-with-identity.js";
/**
 * RF 13 / RF 23. La licencia y el identificador fiscal son declarados, no se
 * verifican contra ningún servicio externo (no hay un registro mundial), así
 * que toda cuenta nace 'pendiente' y solo registra eventos cuando una persona
 * la aprueba (`pnpm db:aprobar-vet`). Sin ese paso, cualquiera podría escribir
 * en el expediente de cualquier mascota (RN 3, RN 10).
 *
 * Igual que el dueño, la cuenta nace inactiva y NO entrega sesión: el correo es el
 * nombre de usuario y el código de 6 dígitos que llega a él la activa (`POST /auth/verify`).
 *
 * Con `identidadCognito` el correo ya está comprobado: la cuenta nace vinculada y sin código, pero sigue
 * 'pendiente' de aprobación.
 */
export async function registrarVeterinario(ports, input, { identidadCognito } = {}) {
    const [correoEnUso] = await db.select().from(veterinarios).where(and(sql `lower(${veterinarios.correo}) = ${input.correo.toLowerCase()}`, sql `${veterinarios.contrasenaHash} IS NOT NULL`)).limit(1);
    // Un alta propia que quedó sin activar (y que nadie aprobó) la completa quien probó el correo en Cognito.
    const aMedias = identidadCognito && correoEnUso && !correoEnUso.correoVerificadoEn && correoEnUso.estado === "pendiente";
    if (correoEnUso && !aMedias) {
        throw new ErrorConflicto("Ya existe una cuenta con este correo");
    }
    const contrasenaHash = await hashContrasena(input.contrasena);
    const declarados = {
        pais: input.pais,
        autoridadEmisora: input.autoridadEmisora,
        numeroLicencia: input.numeroLicencia,
        identificadorFiscal: input.identificadorFiscal ?? null,
    };
    if (aMedias) {
        await activarConIdentidad({
            tabla: veterinarios,
            columnaTitular: "idVeterinario",
            idCuenta: correoEnUso.id,
            cambios: { ...declarados, contrasenaHash, cognitoSub: identidadCognito.sub },
            condicion: eq(veterinarios.estado, "pendiente"),
        });
        const [activada] = await db.select().from(veterinarios).where(eq(veterinarios.id, correoEnUso.id)).limit(1);
        return { veterinario: resumen(activada), requiereVerificacion: false };
    }
    let insertado;
    try {
        [insertado] = await db
            .insert(veterinarios)
            .values({
            subUsuario: randomUUID(),
            ...declarados,
            estado: "pendiente",
            correo: input.correo,
            contrasenaHash,
            ...(identidadCognito ? { cognitoSub: identidadCognito.sub, correoVerificadoEn: new Date() } : {}),
        })
            .returning();
    }
    catch (error) {
        if (esViolacionDeUnicidad(error)) {
            throw new ErrorConflicto("Ya existe una cuenta con este correo");
        }
        throw error;
    }
    if (!insertado) {
        throw new Error("No se pudo crear la cuenta profesional");
    }
    if (identidadCognito) {
        return { veterinario: resumen(insertado), requiereVerificacion: false };
    }
    await emitirCodigoVerificacion(ports, "veterinario", { id: insertado.id, correo: input.correo });
    return { veterinario: resumen(insertado), requiereVerificacion: true };
}

function resumen(cuenta) {
    return {
        id: cuenta.id,
        subUsuario: cuenta.subUsuario,
        pais: cuenta.pais,
        autoridadEmisora: cuenta.autoridadEmisora,
        numeroLicencia: cuenta.numeroLicencia,
        identificadorFiscal: cuenta.identificadorFiscal,
        razonSocial: cuenta.razonSocial,
        estado: cuenta.estado,
        verificadoEn: cuenta.verificadoEn ? cuenta.verificadoEn.toISOString() : null,
    };
}
