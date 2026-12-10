import { SESION_POR_ROL } from "./guardada";

/** Inicio de sesión propio de la API (correo, contraseña y código). Es el de local y el valor por defecto en AWS. */
export function crearProveedorLocal({ api }) {
    return {
        tipo: "local",
        // El servidor decide si la cuenta es de dueño o de veterinario y lo devuelve en `rol`.
        iniciarSesion: (valores) => api.post("/auth/login", valores, { token: null }),
        /** Devuelve lo que la pantalla del código necesita además del rol y el correo. */
        async registrar(rol, datos) {
            // Las rutas van escritas enteras: el contrato web → API las comprueba leyendo este código.
            await (rol === "dueno" ? api.post("/owners", datos) : api.post("/vets", datos));
            return rol === "dueno" ? { contrasena: datos.contrasena } : {};
        },
        async verificar({ rol, correo, codigo, contrasena }) {
            const { token } = await api.post("/auth/verify", { rol, correo, codigo, contrasena }, { token: null });
            return { token, rol };
        },
        reenviarCodigo: ({ rol, correo }) => api.post("/auth/resend-code", { rol, correo }, { token: null }),
        olvideContrasena: ({ correo }) => api.post("/auth/forgot-password", { correo }, { token: null }),
        restablecerContrasena: ({ correo, codigo, contrasenaNueva }) => api.post("/auth/reset-password", { correo, codigo, contrasenaNueva }, { token: null }),
        cambiarContrasena: ({ rol, contrasenaActual, contrasenaNueva }) => api.post("/auth/change-password", { rol, contrasenaActual, contrasenaNueva }, { token: SESION_POR_ROL[rol].leer() }),
    };
}
