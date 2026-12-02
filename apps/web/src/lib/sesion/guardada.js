import { establecerToken, establecerTokenVeterinario, limpiarToken, limpiarTokenVeterinario, obtenerToken, obtenerTokenVeterinario } from "../auth-storage";

/** El token de cada rol, con la misma forma para los dos: dueño y veterinario conviven en el navegador. */
export const SESION_POR_ROL = {
    dueno: { leer: obtenerToken, guardar: establecerToken, borrar: limpiarToken },
    veterinario: { leer: obtenerTokenVeterinario, guardar: establecerTokenVeterinario, borrar: limpiarTokenVeterinario },
};
