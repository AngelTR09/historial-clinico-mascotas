import { and, eq, isNull } from "drizzle-orm";
import { db } from "../../db/client.js";
import { verificacionesCorreo } from "../../db/schema.js";
import { esViolacionDeUnicidad } from "../../domain/db-errors.js";
import { ErrorConflicto } from "../../domain/errors.js";

/**
 * Activa una cuenta que nadie había activado, porque Cognito ya comprobó el correo. En la misma transacción se
 * anulan los códigos pendientes: uno de ellos podría traer una contraseña elegida por otra persona, que
 * `verificarCorreo` aplicaría si después se volviera al inicio de sesión local.
 * `condicion` exige que la cuenta siga sin activar y sin vincular: si cambió mientras tanto, 409.
 */
export async function activarConIdentidad({ tabla, columnaTitular, idCuenta, cambios, condicion }) {
    try {
        await db.transaction(async (tx) => {
            const actualizadas = await tx
                .update(tabla)
                .set({ ...cambios, correoVerificadoEn: new Date(), intentosFallidos: 0, bloqueadoHasta: null })
                .where(and(eq(tabla.id, idCuenta), isNull(tabla.correoVerificadoEn), isNull(tabla.cognitoSub), condicion))
                .returning({ id: tabla.id });
            if (actualizadas.length === 0) {
                throw new ErrorConflicto("Esta cuenta ya fue activada");
            }
            await tx
                .update(verificacionesCorreo)
                .set({ consumidoEn: new Date() })
                .where(and(eq(verificacionesCorreo[columnaTitular], idCuenta), isNull(verificacionesCorreo.consumidoEn)));
        });
    }
    catch (error) {
        if (esViolacionDeUnicidad(error)) {
            throw new ErrorConflicto("Ya existe una cuenta con este correo");
        }
        throw error;
    }
}
