import { and, eq, sql } from "drizzle-orm";
import { encryptSecret, hmacWithPepper } from "../../crypto/symmetric.js";
import { db } from "../../db/client.js";
import { duenos } from "../../db/schema.js";
import { esViolacionDeUnicidad } from "../../domain/db-errors.js";
import { ErrorConflicto } from "../../domain/errors.js";
import { hashContrasena } from "../../crypto/password.js";
import { emitirCodigoVerificacion } from "./account-auth.js";
import { activarConIdentidad } from "./activate-with-identity.js";
/**
 * RF 01. El documento se toma como lo declara el dueño: no se contrasta
 * con ningún servicio externo. Solo se cifra en la columna y se indexa por
 * su HMAC (RN 4), lo que además impide dos cuentas con el mismo documento.
 *
 * La cuenta nace inactiva y NO entrega sesión: queda a la espera del código de 6
 * dígitos que llega al correo (`POST /auth/verify`). El correo es el nombre de usuario.
 *
 * Con `identidadCognito` (alta tras confirmar el correo en Cognito) la cuenta nace activa y vinculada, y no se
 * envía ningún código.
 */
export async function registrarDueno(ports, input, { identidadCognito } = {}) {
    const hmacDocumento = hmacWithPepper(input.numeroDocumento);
    const [existente] = await db
        .select({ id: duenos.id, correo: duenos.correo, contrasenaHash: duenos.contrasenaHash, correoVerificadoEn: duenos.correoVerificadoEn })
        .from(duenos)
        .where(eq(duenos.hmacDocumento, hmacDocumento))
        .limit(1);
    if (existente) {
        // Un veterinario pudo haber registrado a este dueño sin contraseña: la cuenta se reclama
        // con el mismo documento y el mismo correo que dejó el veterinario. El código de 6 dígitos
        // va a ESE correo, así que solo quien tiene el buzón puede activarla.
        const mismoCorreo = existente.correo.toLowerCase() === input.correo.toLowerCase();
        if (identidadCognito && mismoCorreo && !existente.correoVerificadoEn) {
            return activarDuenoConCognito(existente, input, identidadCognito);
        }
        if (!identidadCognito && !existente.contrasenaHash && mismoCorreo) {
            return reclamarCuentaSinActivar(ports, existente, input);
        }
        throw new ErrorConflicto("Ya existe una cuenta registrada con este documento");
    }
    const [correoEnUso] = await db.select({ id: duenos.id }).from(duenos).where(and(sql `lower(${duenos.correo}) = ${input.correo.toLowerCase()}`, sql `${duenos.contrasenaHash} IS NOT NULL`)).limit(1);
    if (correoEnUso) {
        throw new ErrorConflicto("Ya existe una cuenta con este correo");
    }
    const contrasenaHash = await hashContrasena(input.contrasena);
    let insertado;
    try {
        [insertado] = await db
        .insert(duenos)
        .values({
        tipoDocumento: input.tipoDocumento,
        numeroDocumentoCifrado: encryptSecret(input.numeroDocumento),
        hmacDocumento,
        nombres: input.nombres,
        apellidos: input.apellidos,
        correo: input.correo,
        telefonoCifrado: input.telefono ? encryptSecret(input.telefono) : null,
        fechaConsentimiento: new Date(),
        contrasenaHash,
        ...(identidadCognito ? { cognitoSub: identidadCognito.sub, correoVerificadoEn: new Date() } : {}),
    })
        .returning({ id: duenos.id });
    }
    catch (error) {
        // Otro alta con el mismo correo ganó la carrera entre la consulta y el INSERT.
        if (esViolacionDeUnicidad(error)) {
            throw new ErrorConflicto("Ya existe una cuenta con este correo");
        }
        throw error;
    }
    if (!insertado) {
        throw new Error("No se pudo crear el dueño");
    }
    if (identidadCognito) {
        return { idDueno: insertado.id, requiereVerificacion: false };
    }
    await emitirCodigoVerificacion(ports, "dueno", { id: insertado.id, correo: input.correo });
    return { idDueno: insertado.id, requiereVerificacion: true };
}

/**
 * Cuenta creada por un veterinario (sin contraseña) o alta propia que quedó a medias, reclamada por quien probó el
 * correo en Cognito. De la primera se conservan los datos que registró el veterinario, como en el reclamo local;
 * en la segunda mandan los que se acaban de enviar, porque nadie llegó a usar los anteriores.
 */
async function activarDuenoConCognito(existente, input, { sub }) {
    const propios = existente.contrasenaHash
        ? { nombres: input.nombres, apellidos: input.apellidos, tipoDocumento: input.tipoDocumento, telefonoCifrado: input.telefono ? encryptSecret(input.telefono) : null }
        : {};
    await activarConIdentidad({
        tabla: duenos,
        columnaTitular: "idDueno",
        idCuenta: existente.id,
        cambios: { ...propios, contrasenaHash: await hashContrasena(input.contrasena), cognitoSub: sub, fechaConsentimiento: new Date() },
    });
    return { idDueno: existente.id, requiereVerificacion: false };
}

/**
 * Reclama una cuenta creada por un veterinario. La contraseña elegida NO se guarda en la cuenta: queda como
 * pendiente junto al código y solo se aplica cuando se verifica el código y se repite esa contraseña
 * (`verificarCorreo`). Así quien conozca el documento y el correo no puede dejar la cuenta bloqueada para el
 * dueño real ni activarla con una contraseña ajena. Un reclamo nuevo reemplaza al anterior.
 */
async function reclamarCuentaSinActivar(ports, existente, input) {
    const [correoEnUso] = await db.select({ id: duenos.id }).from(duenos).where(and(sql `lower(${duenos.correo}) = ${input.correo.toLowerCase()}`, sql `${duenos.contrasenaHash} IS NOT NULL`)).limit(1);
    if (correoEnUso) {
        throw new ErrorConflicto("Ya existe una cuenta con este correo");
    }
    await emitirCodigoVerificacion(ports, "dueno", { id: existente.id, correo: existente.correo }, { contrasenaPendienteHash: await hashContrasena(input.contrasena) });
    return { idDueno: existente.id, requiereVerificacion: true };
}
