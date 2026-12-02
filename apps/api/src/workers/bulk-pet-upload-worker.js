import { and, eq } from "drizzle-orm";
import { createHash } from "node:crypto";
import { registrarAuditoria } from "../audit/record-audit.js";
import { db } from "../db/client.js";
import { duenos, mascotas, registroAuditoria } from "../db/schema.js";
import { registrarMascota } from "../use-cases/pets/register-pet.js";
import { solicitarProyeccionPerfilPublico } from "../use-cases/public/request-public-profile-projection.js";

/** UUID estable para la mascota `posicion` de un trabajo: un reintento del lote produce los mismos. */
export function idDeMascotaDelLote(idTrabajo, posicion) {
    const bytes = createHash("sha256").update(`${idTrabajo}:${posicion}`).digest().subarray(0, 16);
    bytes[6] = (bytes[6] & 0x0f) | 0x50;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    const hex = bytes.toString("hex");
    return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

async function yaExiste(idMascota) {
    if (!idMascota) return false;
    const [fila] = await db.select({ id: mascotas.id }).from(mascotas).where(eq(mascotas.id, idMascota)).limit(1);
    return Boolean(fila);
}

/**
 * RN 9: si un intento anterior creó la mascota pero murió antes de auditarla, se audita ahora. La auditoría no
 * está indexada por mascota, así que solo se consulta en un reintento y no en cada alta.
 */
function auditar(idDueno, idMascota) {
    return registrarAuditoria({ tipoActor: "dueno", idActor: idDueno, idMascota, accion: "crear_mascota", ip: "0.0.0.0" });
}

async function auditarSiFalta(idDueno, idMascota) {
    const [fila] = await db
        .select({ id: registroAuditoria.id })
        .from(registroAuditoria)
        .where(and(eq(registroAuditoria.idMascota, idMascota), eq(registroAuditoria.accion, "crear_mascota")))
        .limit(1);
    if (!fila) {
        await auditar(idDueno, idMascota);
    }
}

/** Crea la mascota, o reconoce que un intento anterior ya la creó (`nueva: false`). */
async function crearSiFalta(ports, idDueno, input, idMascota) {
    if (await yaExiste(idMascota)) return { id: idMascota, nueva: false };
    try {
        const creada = await registrarMascota(ports, idDueno, input, { id: idMascota, proyectar: false });
        return { id: creada.id, nueva: true };
    }
    catch (error) {
        // Dos entregas del mismo mensaje a la vez: la otra la creó entre la consulta y el alta.
        if (await yaExiste(idMascota)) return { id: idMascota, nueva: false };
        throw error;
    }
}

/**
 * Consumidor del tema 'bulk-pet-upload' (PuertoCola); en la nube es la Lambda `carga-masiva`. A diferencia
 * de la camada, procesa cada mascota por separado, nunca en una sola
 * transacción del lote completo: a 100 expedientes, sostener una
 * transacción tan larga sería justo el problema que la sección 12
 * advierte evitar ("no bloquear las escrituras del resto"). Un fallo en
 * una mascota no aborta el resto: se registra y se sigue.
 *
 * SQS entrega al menos una vez: si el lote se repite (la función murió a la mitad o falló el aviso final),
 * las mascotas ya creadas no se duplican. El correo de resultado sí puede llegar dos veces.
 */
export function registrarTrabajadorCargaMasivaMascotas(ports) {
    ports.cola.subscribe("bulk-pet-upload", async (trabajo) => {
        let exitosas = 0;
        let fallidas = 0;
        for (const [posicion, input] of trabajo.mascotas.entries()) {
            const idEsperado = trabajo.idTrabajo ? idDeMascotaDelLote(trabajo.idTrabajo, posicion) : undefined;
            try {
                const { id: idMascota, nueva } = await crearSiFalta(ports, trabajo.idDueno, input, idEsperado);
                // Se espera: una Lambda se congela al terminar y el envío quedaría a medias.
                await solicitarProyeccionPerfilPublico(ports, idMascota);
                if (nueva) {
                    await auditar(trabajo.idDueno, idMascota);
                }
                else {
                    await auditarSiFalta(trabajo.idDueno, idMascota);
                }
                exitosas++;
            }
            catch (err) {
                fallidas++;
                // Solo el mensaje: el error de la base puede traer los datos de la fila (RN 5).
                console.error(`[bulk-pet-upload] fallo creando la mascota ${posicion + 1} del lote:`, err.message);
            }
        }
        const [dueno] = await db.select({ correo: duenos.correo }).from(duenos).where(eq(duenos.id, trabajo.idDueno)).limit(1);
        if (dueno) {
            await ports.notificacion.notify({
                to: dueno.correo,
                template: "carga_masiva_completada",
                data: { total: trabajo.mascotas.length, exitosas, fallidas },
            });
        }
    });
}
