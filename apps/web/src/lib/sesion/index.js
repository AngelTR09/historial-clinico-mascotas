import { api } from "../../api/client";
import { SESION_POR_ROL } from "./guardada";
import { crearProveedorLocal } from "./local";
import { usarProveedor } from "./vigente";

export { SESION_POR_ROL };

let cargando = null;

async function cargar() {
    const { autenticacion } = await api.get("/config", { token: null });
    if (autenticacion?.proveedor !== "cognito") {
        return crearProveedorLocal({ api });
    }
    // La librería de Cognito solo se descarga si el entorno la usa.
    const [{ crearProveedorCognito }, { crearClienteCognito }] = await Promise.all([import("./cognito"), import("./cognito-cliente")]);
    return crearProveedorCognito({ api, cliente: crearClienteCognito(autenticacion) });
}

/**
 * Quién inicia las sesiones en este entorno (lo dice la API en `GET /config`). Se pregunta una vez; si falla,
 * la siguiente llamada vuelve a preguntar. Nunca se supone un proveedor.
 */
export function proveedorSesion() {
    cargando ??= cargar().catch((error) => {
        cargando = null;
        throw error;
    });
    return cargando;
}
// El cliente de la API pide por aquí la renovación (`vigente.js`), sin depender de este módulo.
usarProveedor(proveedorSesion);
/** Solo para las pruebas. */
export function olvidarProveedor() {
    cargando = null;
}

/** Borra la sesión de este navegador al instante y, con Cognito, revoca además el token de renovación. */
export async function cerrarSesion(rol) {
    SESION_POR_ROL[rol].borrar();
    try {
        const proveedor = await proveedorSesion();
        await proveedor.cerrarSesion?.(rol);
    }
    catch {
        // Sin conexión no se puede revocar; la sesión local ya quedó borrada.
    }
}
