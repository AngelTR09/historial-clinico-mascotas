import { AuthenticationDetails, CognitoUser, CognitoUserAttribute, CognitoUserPool } from "amazon-cognito-identity-js";

const PREFIJO = "hcm.cognito.";

/** Almacén en memoria: la sesión recién abierta no se guarda hasta saber a qué rol pertenece. */
function almacenEnMemoria() {
    const datos = new Map();
    return {
        datos,
        setItem: (clave, valor) => void datos.set(clave, String(valor)),
        getItem: (clave) => datos.get(clave) ?? null,
        removeItem: (clave) => void datos.delete(clave),
        clear: () => datos.clear(),
    };
}

/**
 * Almacén persistente de un rol. Cada rol tiene el suyo porque la librería recuerda un solo "último usuario" por
 * almacén: con uno compartido, renovar la sesión del dueño podría escribir sobre la del veterinario.
 */
function almacenDeRol(rol) {
    const prefijo = `${PREFIJO}${rol}.`;
    const propias = () => Object.keys(localStorage).filter((clave) => clave.startsWith(prefijo));
    return {
        setItem: (clave, valor) => localStorage.setItem(prefijo + clave, valor),
        getItem: (clave) => localStorage.getItem(prefijo + clave),
        removeItem: (clave) => localStorage.removeItem(prefijo + clave),
        clear: () => propias().forEach((clave) => localStorage.removeItem(clave)),
    };
}

const prometer = (ejecutar) => new Promise((resolver, rechazar) => ejecutar((error, valor) => (error ? rechazar(error) : resolver(valor))));
const fallo = (code) => Object.assign(new Error(code), { code });

/**
 * Envoltorio con promesas de `amazon-cognito-identity-js`. No decide nada: eso está en `cognito.js`.
 * La contraseña se comprueba por SRP, que es lo único que admite el cliente web del user pool.
 */
export function crearClienteCognito({ idGrupoUsuarios, idCliente }) {
    const grupo = (almacen) => new CognitoUserPool({ UserPoolId: idGrupoUsuarios, ClientId: idCliente, Storage: almacen });
    const usuario = (correo, almacen = almacenEnMemoria()) => new CognitoUser({ Username: correo.trim().toLowerCase(), Pool: grupo(almacen), Storage: almacen });

    async function renovarSesion(cognito) {
        const actual = await prometer((listo) => cognito.getSession(listo));
        const nueva = await prometer((listo) => cognito.refreshSession(actual.getRefreshToken(), listo));
        return nueva.getAccessToken().getJwtToken();
    }

    return {
        registrar: (correo, contrasena) => prometer((listo) => grupo(almacenEnMemoria()).signUp(correo, contrasena, [new CognitoUserAttribute({ Name: "email", Value: correo })], null, listo)),
        confirmar: (correo, codigo) => prometer((listo) => usuario(correo).confirmRegistration(codigo, false, listo)),
        reenviar: (correo) => prometer((listo) => usuario(correo).resendConfirmationCode(listo)),
        async entrar(correo, contrasena) {
            const memoria = almacenEnMemoria();
            const cognito = usuario(correo, memoria);
            const sesion = await new Promise((resolver, rechazar) => {
                // MFA y cambio de contraseña obligatorio no están habilitados en el user pool.
                const noAdmitido = () => rechazar(fallo("PasswordResetRequiredException"));
                cognito.authenticateUser(new AuthenticationDetails({ Username: correo.trim().toLowerCase(), Password: contrasena }), {
                    onSuccess: resolver,
                    onFailure: rechazar,
                    newPasswordRequired: noAdmitido,
                    mfaRequired: noAdmitido,
                    totpRequired: noAdmitido,
                });
            });
            return {
                acceso: sesion.getAccessToken().getJwtToken(),
                identidad: sesion.getIdToken().getJwtToken(),
                renovar: () => renovarSesion(cognito),
                guardar(rol) {
                    const destino = almacenDeRol(rol);
                    destino.clear();
                    for (const [clave, valor] of memoria.datos) destino.setItem(clave, valor);
                },
            };
        },
        async renovar(rol) {
            const cognito = grupo(almacenDeRol(rol)).getCurrentUser();
            if (!cognito) throw fallo("SinSesion");
            return renovarSesion(cognito);
        },
        /** Cognito manda al correo un código para poner una contraseña nueva. */
        pedirRecuperacion: (correo) => new Promise((resolver, rechazar) => usuario(correo).forgotPassword({ onSuccess: resolver, onFailure: rechazar })),
        restablecer: (correo, codigo, nueva) => new Promise((resolver, rechazar) => usuario(correo).confirmPassword(codigo, nueva, { onSuccess: resolver, onFailure: rechazar })),
        /** Cambia la contraseña del usuario con la sesión abierta de ese rol. Cognito comprueba la actual. */
        async cambiarContrasena(rol, actual, nueva) {
            const cognito = grupo(almacenDeRol(rol)).getCurrentUser();
            if (!cognito) throw fallo("SinSesion");
            await prometer((listo) => cognito.getSession(listo));
            await prometer((listo) => cognito.changePassword(actual, nueva, listo));
        },
        /** Revoca el token de renovación y borra lo guardado. Si no hay red, al menos se borra en este navegador. */
        async salir(rol) {
            const almacen = almacenDeRol(rol);
            try {
                const cognito = grupo(almacen).getCurrentUser();
                if (cognito) await new Promise((listo) => cognito.signOut(listo));
            }
            finally {
                almacen.clear();
            }
        },
        olvidar: (rol) => almacenDeRol(rol).clear(),
    };
}
