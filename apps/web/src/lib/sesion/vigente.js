import { SESION_POR_ROL } from "./guardada";

/**
 * Módulo aparte porque lo usa el cliente de la API: si importara `index.js`, que a su vez usa ese cliente, habría
 * un ciclo. `index.js` entrega aquí la forma de obtener el proveedor de sesión.
 */
let obtenerProveedor = null;
export function usarProveedor(funcion) {
    obtenerProveedor = funcion;
}

// Un token al que le queda menos que esto se renueva antes de usarlo.
const MARGEN_SEGUNDOS = 60;

function reclamaciones(token) {
    try {
        const cuerpo = token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
        return JSON.parse(atob(cuerpo.padEnd(Math.ceil(cuerpo.length / 4) * 4, "=")));
    }
    catch {
        return null;
    }
}
const porVencer = (token) => {
    const vence = reclamaciones(token)?.exp;
    return typeof vence === "number" && vence - Date.now() / 1000 < MARGEN_SEGUNDOS;
};

/**
 * El token con el que de verdad se debe llamar a la API. Con Cognito el de acceso dura una hora: si está por
 * vencer se renueva. Con la sesión local, o si no es el token de una sesión guardada, se devuelve tal cual.
 */
export async function tokenVigente(token) {
    if (!token || !porVencer(token)) return token;
    const sujeto = reclamaciones(token).sub;
    const roles = Object.keys(SESION_POR_ROL);
    const rol = roles.find((r) => SESION_POR_ROL[r].leer() === token)
        ?? roles.find((r) => sujeto && reclamaciones(SESION_POR_ROL[r].leer() ?? "")?.sub === sujeto);
    if (!rol) return token;
    // Una pantalla puede tener en la mano un token viejo mientras ya se guardó el renovado.
    const guardado = SESION_POR_ROL[rol].leer();
    if (guardado !== token && !porVencer(guardado)) return guardado;
    const proveedor = await obtenerProveedor?.().catch(() => null);
    return proveedor?.renovar ? proveedor.renovar(rol) : token;
}
