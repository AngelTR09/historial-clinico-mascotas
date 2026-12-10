import { esquemaCambioContrasena, esquemaInicioSesion, esquemaOlvidoContrasena, esquemaReenvioCodigo, esquemaRestablecerContrasena, esquemaVerificacionCorreo } from "@hcm/shared";
import { fabricaExigirDueno, fabricaExigirSesionLocal, fabricaExigirVeterinario } from "../plugins/auth.js";
import { cambiarContrasena, iniciarSesion, reenviarCodigo, restablecerContrasena, solicitarRestablecimiento, verificarCorreo } from "../use-cases/accounts/account-auth.js";
/**
 * Inicio de sesión de dueños y veterinarios (RNF 03 y 06). Son públicas a propósito: es donde
 * nace la sesión. Con `PROVEEDOR_AUTENTICACION=cognito` responden 409: la sesión se inicia en Cognito.
 */
export async function rutasAutenticacion(app, opts) {
    const soloLocal = { preHandler: fabricaExigirSesionLocal(opts.ports) };
    app.post("/auth/login", soloLocal, async (request) => {
        const input = esquemaInicioSesion.parse(request.body);
        return iniciarSesion(opts.ports, input);
    });
    app.post("/auth/verify", soloLocal, async (request) => {
        const input = esquemaVerificacionCorreo.parse(request.body);
        return verificarCorreo(opts.ports, input);
    });
    // Con sesión: el `rol` del cuerpo dice qué token se exige. Un token de otro rol no pasa.
    const exigirDueno = fabricaExigirDueno(opts.ports);
    const exigirVeterinario = fabricaExigirVeterinario(opts.ports);
    const exigirCuenta = async (request, reply) => (request.body?.rol === "veterinario" ? exigirVeterinario(request, reply) : exigirDueno(request, reply));
    app.post("/auth/change-password", { preHandler: [soloLocal.preHandler, exigirCuenta] }, async (request, reply) => {
        const { rol, contrasenaActual, contrasenaNueva } = esquemaCambioContrasena.parse(request.body);
        const idCuenta = rol === "veterinario" ? request.idVeterinario : request.idDueno;
        await cambiarContrasena({ rol, idCuenta, contrasenaActual, contrasenaNueva });
        reply.code(204);
    });
    // "Olvidé mi contraseña": sin sesión. Igual que el reenvío, responde 202 exista o no el correo.
    app.post("/auth/forgot-password", soloLocal, async (request, reply) => {
        const input = esquemaOlvidoContrasena.parse(request.body);
        await solicitarRestablecimiento(opts.ports, input);
        reply.code(202);
        return { enviado: true };
    });
    app.post("/auth/reset-password", soloLocal, async (request, reply) => {
        const input = esquemaRestablecerContrasena.parse(request.body);
        await restablecerContrasena(input);
        reply.code(204);
    });
    // Siempre 202 y el mismo cuerpo, exista o no el correo: no se puede enumerar cuentas.
    app.post("/auth/resend-code", soloLocal, async (request, reply) => {
        const input = esquemaReenvioCodigo.parse(request.body);
        await reenviarCodigo(opts.ports, input);
        reply.code(202);
        return { enviado: true };
    });
}
