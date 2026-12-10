import { ErrorApi } from "../../api/client";
import { SESION_POR_ROL } from "./guardada";

/** La persona entró en Cognito pero todavía no tiene cuenta en la aplicación (o faltan datos para crearla). */
export class ErrorPerfilPendiente extends Error {
    rol;
    constructor(rol, motivo) {
        super(motivo ?? "Completa tus datos para terminar el registro");
        this.name = "ErrorPerfilPendiente";
        this.rol = rol ?? "dueno";
        this.motivo = motivo ?? null;
    }
}

const ERRORES = {
    NotAuthorizedException: [401, "Credenciales inválidas"],
    UserNotFoundException: [401, "Credenciales inválidas"],
    CodeMismatchException: [401, "Código inválido o vencido"],
    ExpiredCodeException: [401, "Código inválido o vencido"],
    UsernameExistsException: [409, "Ya hay una cuenta o un registro a medias con este correo. Inicia sesión con tu contraseña"],
    InvalidPasswordException: [400, "La contraseña no cumple la política de seguridad"],
    InvalidParameterException: [400, "Revisa los datos ingresados"],
    PasswordResetRequiredException: [403, "Tu cuenta necesita una contraseña nueva. Pide ayuda al equipo de Historial Clínico Mascotas"],
    LimitExceededException: [429, "Demasiados intentos. Intenta de nuevo en unos minutos"],
    TooManyRequestsException: [429, "Demasiados intentos. Intenta de nuevo en unos minutos"],
    TooManyFailedAttemptsException: [429, "Demasiados intentos. Intenta de nuevo en unos minutos"],
};
const SIN_SERVICIO = [503, "No se pudo contactar el inicio de sesión. Revisa tu conexión e intenta de nuevo"];
// Cognito ya no reconoce la sesión guardada: no sirve reintentar, hay que volver a entrar.
const SESION_TERMINADA = new Set(["NotAuthorizedException", "UserNotFoundException", "SinSesion"]);

const codigoDe = (error) => error?.code ?? error?.name;

/** Convierte un error de Cognito en el mismo `ErrorApi` que usan las pantallas. */
function traducir(error) {
    if (error instanceof ErrorApi || error instanceof ErrorPerfilPendiente) return error;
    const [estado, mensaje] = ERRORES[codigoDe(error)] ?? SIN_SERVICIO;
    return new ErrorApi(mensaje, estado, {});
}

/**
 * Inicio de sesión contra el user pool de Cognito. La contraseña va solo a Cognito (por SRP, sin viajar). A la API
 * se le mandan los tokens: `vincular` une el usuario con su cuenta y `registro` la crea. Las dos lo ponen en el
 * grupo de su rol, así que después se renueva la sesión para recibir un token que ya lo traiga.
 */
export function crearProveedorCognito({ api, cliente }) {
    const renovando = new Map();

    async function abrir({ correo, contrasena, rol, datos }) {
        const sesion = await cliente.entrar(correo, contrasena);
        const llamada = { token: sesion.acceso };
        let vinculo;
        try {
            vinculo = await api.post("/auth/cognito/vincular", { rol, tokenIdentidad: sesion.identidad }, llamada);
        }
        catch (error) {
            if (!(error instanceof ErrorApi && error.status === 404)) throw error;
            if (!datos) throw new ErrorPerfilPendiente(rol);
            try {
                vinculo = await api.post("/auth/cognito/registro", { rol: rol ?? "dueno", tokenIdentidad: sesion.identidad, datos }, llamada);
            }
            catch (fallo) {
                // Datos rechazados (documento repetido, campo inválido): se corrigen en el formulario.
                if (fallo instanceof ErrorApi && (fallo.status === 400 || fallo.status === 409)) {
                    throw new ErrorPerfilPendiente(rol, fallo.message);
                }
                throw fallo;
            }
        }
        const token = await sesion.renovar();
        sesion.guardar(vinculo.rol);
        SESION_POR_ROL[vinculo.rol].guardar(token);
        return { token, rol: vinculo.rol };
    }
    const conErroresTraducidos = (tarea) => tarea.catch((error) => {
        throw traducir(error);
    });

    async function renovarUnaVez(rol) {
        try {
            const token = await cliente.renovar(rol);
            // Mientras se renovaba pudo cerrarse la sesión: no se vuelve a abrir.
            if (!SESION_POR_ROL[rol].leer()) return null;
            SESION_POR_ROL[rol].guardar(token);
            return token;
        }
        catch (error) {
            if (SESION_TERMINADA.has(codigoDe(error))) {
                SESION_POR_ROL[rol].borrar();
                cliente.olvidar(rol);
                return null;
            }
            // Sin red o con Cognito caído la sesión sigue siendo válida: el error es pasajero y se reintenta.
            throw traducir(error);
        }
    }

    return {
        tipo: "cognito",
        async iniciarSesion({ correo, contrasena }, { rol } = {}) {
            try {
                return await abrir({ correo, contrasena, rol });
            }
            catch (error) {
                if (codigoDe(error) === "UserNotConfirmedException") {
                    throw new ErrorApi("Debes verificar tu correo con el código que te enviamos", 403, {
                        rol: rol ?? "dueno",
                        estado: { contrasena, rolPorDescubrir: !rol },
                    });
                }
                throw traducir(error);
            }
        },
        /** Crea el usuario en Cognito. Los datos del perfil esperan en la pantalla del código. */
        async registrar(_rol, { correo, contrasena, ...datos }) {
            await conErroresTraducidos(cliente.registrar(correo.trim().toLowerCase(), contrasena));
            return { contrasena, datos };
        },
        async verificar({ rol, correo, codigo, contrasena, datos, rolPorDescubrir }) {
            try {
                await cliente.confirmar(correo, codigo);
            }
            catch (error) {
                // Si ya estaba confirmado (se confirmó y falló el paso siguiente) se continúa con la contraseña.
                const yaConfirmado = codigoDe(error) === "NotAuthorizedException" && /CONFIRMED/.test(error.message ?? "");
                if (!yaConfirmado) throw traducir(error);
            }
            // Sin la contraseña a mano no se puede abrir la sesión: queda confirmado y entra desde el inicio.
            if (!contrasena) return { token: null, rol };
            return conErroresTraducidos(abrir({ correo, contrasena, rol: rolPorDescubrir ? undefined : rol, datos }));
        },
        completar: ({ rol, datos, correo, contrasena }) => conErroresTraducidos(abrir({ correo, contrasena, rol, datos })),
        async reenviarCodigo({ correo }) {
            try {
                await cliente.reenviar(correo);
            }
            catch (error) {
                // Mismo resultado exista o no la cuenta, y aunque ya esté confirmada.
                if (!["UserNotFoundException", "InvalidParameterException"].includes(codigoDe(error))) throw traducir(error);
            }
        },
        /** Token nuevo para el rol; `null` si la sesión terminó. Las llamadas simultáneas comparten una renovación. */
        renovar(rol) {
            if (!renovando.has(rol)) {
                renovando.set(rol, renovarUnaVez(rol).finally(() => renovando.delete(rol)));
            }
            return renovando.get(rol);
        },
        cerrarSesion: (rol) => cliente.salir(rol),
        async olvideContrasena({ correo }) {
            try {
                await cliente.pedirRecuperacion(correo);
            }
            catch (error) {
                // Mismo resultado exista o no la cuenta, y aunque no haya terminado de confirmarse.
                if (!["UserNotFoundException", "InvalidParameterException"].includes(codigoDe(error))) throw traducir(error);
            }
        },
        restablecerContrasena: ({ correo, codigo, contrasenaNueva }) => conErroresTraducidos(cliente.restablecer(correo, codigo, contrasenaNueva)),
        async cambiarContrasena({ rol, contrasenaActual, contrasenaNueva }) {
            try {
                await cliente.cambiarContrasena(rol, contrasenaActual, contrasenaNueva);
            }
            catch (error) {
                // Aquí "no autorizado" es la contraseña actual equivocada, no una sesión terminada.
                if (codigoDe(error) === "NotAuthorizedException") throw new ErrorApi("La contraseña actual no es correcta", 400, {});
                throw traducir(error);
            }
        },
    };
}
