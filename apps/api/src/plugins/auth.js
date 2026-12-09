import { eq } from "drizzle-orm";
import { db } from "../db/client.js";
import { duenos } from "../db/schema.js";
import { ErrorConflicto, ErrorProhibido, ErrorNoAutorizado, ErrorServicioNoDisponible } from "../domain/errors.js";
export function tokenBearer(request) {
    const header = request.headers.authorization;
    if (!header?.startsWith("Bearer ")) {
        throw new ErrorNoAutorizado("Falta el token Bearer");
    }
    return header.slice("Bearer ".length);
}
/**
 * Un token que no vale es un 401. Si no se pudo comprobar (el proveedor de identidad o la base no responden)
 * es un 503: contestar 401 cerraría la sesión de quien sí la tiene.
 */
function errorDeSesion(error) {
    return error instanceof ErrorServicioNoDisponible ? error : new ErrorNoAutorizado("Token inválido o expirado");
}
/** La sesión la lleva un proveedor externo (Cognito): la API verifica tokens, pero no inicia sesiones. */
export function usaSesionExterna(ports) {
    return typeof ports.autenticacion.verificarIdentidad === "function";
}
/**
 * Cierra las rutas del inicio de sesión propio (alta, código y contraseña) cuando autentica un proveedor externo:
 * dejarlas abiertas permitiría probar contraseñas o crear cuentas sin un correo comprobado por ese proveedor.
 */
export function fabricaExigirSesionLocal(ports) {
    return async function exigirSesionLocal() {
        if (usaSesionExterna(ports)) {
            throw new ErrorConflicto("La sesión se inicia con Cognito");
        }
    };
}
/**
 * Exige `Authorization: Bearer <token>` de dueño y adjunta `request.idDueno`. Una cuenta suspendida por un
 * administrador conserva su sesión pero no puede hacer nada: se rechaza con 403 antes de llegar a la ruta.
 */
export function fabricaExigirDueno(ports) {
    return async function exigirDueno(request, _reply) {
        try {
            const { idDueno } = await ports.autenticacion.verifyOwnerToken(tokenBearer(request));
            request.idDueno = idDueno;
        }
        catch (error) {
            throw errorDeSesion(error);
        }
        const [cuenta] = await db.select({ suspendidoEn: duenos.suspendidoEn, esAdministrador: duenos.esAdministrador, esAdministradorGeneral: duenos.esAdministradorGeneral }).from(duenos).where(eq(duenos.id, request.idDueno)).limit(1);
        if (cuenta?.suspendidoEn) {
            throw new ErrorProhibido("Tu cuenta está suspendida. Comunícate con el administrador.");
        }
        request.esAdministrador = cuenta?.esAdministrador === true;
        request.esAdministradorGeneral = cuenta?.esAdministradorGeneral === true;
    };
}
/** Como `exigirDueno`, pero además la cuenta tiene que ser de administrador. */
export function fabricaExigirAdministrador(ports) {
    const exigirDueno = fabricaExigirDueno(ports);
    return async function exigirAdministrador(request, reply) {
        await exigirDueno(request, reply);
        if (!request.esAdministrador) {
            throw new ErrorProhibido("Solo un administrador puede hacer esto");
        }
    };
}
/** Solo el administrador general: lo que afecta a los demás administradores. */
export function fabricaExigirAdministradorGeneral(ports) {
    const exigirAdministrador = fabricaExigirAdministrador(ports);
    return async function exigirAdministradorGeneral(request, reply) {
        await exigirAdministrador(request, reply);
        if (!request.esAdministradorGeneral) {
            throw new ErrorProhibido("Solo el administrador general puede hacer esto");
        }
    };
}
/** Exige el token de cuenta profesional del veterinario y adjunta `request.idVeterinario`. */
export function fabricaExigirVeterinario(ports) {
    return async function exigirVeterinario(request, _reply) {
        try {
            const { idVeterinario } = await ports.autenticacion.verifyVetToken(tokenBearer(request));
            request.idVeterinario = idVeterinario;
        }
        catch (error) {
            throw errorDeSesion(error);
        }
    };
}
/**
 * RN 10: exige el token de acceso acotado (nacido de escanear el QR de
 * la mascota) y que apunte exactamente a la mascota de la URL. Un
 * acceso obtenido para una mascota nunca sirve para otra.
 */
export function fabricaExigirAccesoVeterinarioMascota(ports) {
    return async function exigirAccesoVeterinarioMascota(request, _reply) {
        const { idMascota: petIdParam } = request.params;
        let idVeterinario;
        let idMascota;
        try {
            ({ idVeterinario, idMascota } = await ports.autenticacion.verifyVetPetAccessToken(tokenBearer(request)));
        }
        catch {
            throw new ErrorNoAutorizado("Acceso de validación inválido o expirado");
        }
        if (petIdParam && idMascota !== petIdParam) {
            throw new ErrorProhibido("Este acceso no corresponde a esta mascota");
        }
        request.idVeterinario = idVeterinario;
        request.idMascotaAcceso = idMascota;
    };
}
