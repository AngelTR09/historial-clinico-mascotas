import { ROLES_SESION, rolSesionSchema } from "@hcm/shared";
import { z } from "zod";
import { registrarAuditoria } from "../audit/record-audit.js";
import { ErrorNoEncontrado } from "../domain/errors.js";
import { tokenBearer } from "../plugins/auth.js";
import { registrarCuentaCognito, vincularCuentaCognito } from "../use-cases/accounts/cognito-accounts.js";

const tokenIdentidad = z.string().min(1).max(8192);
const esquemaVinculo = z.object({ rol: rolSesionSchema.optional(), tokenIdentidad });
// `datos` es el formulario de alta sin correo ni contraseña: el caso de uso lo valida según el rol.
const esquemaRegistro = z.object({ rol: rolSesionSchema, tokenIdentidad, datos: z.record(z.string(), z.unknown()) });

/**
 * Solo existen con `PROVEEDOR_AUTENTICACION=cognito`. La persona ya inició sesión en Cognito y manda su token de
 * acceso en `Authorization` y su token de identidad, que trae el correo comprobado por Cognito.
 *
 *   - `vincular`: une ese usuario con la cuenta verificada que ya existe con su correo. Sin `rol` prueba primero
 *     como dueño y después como veterinario. 404 si no hay cuenta: toca completar el alta.
 *   - `registro`: crea (o reclama) la cuenta con los datos del formulario. El correo sale del token, nunca del cuerpo.
 *
 * Las dos ponen al usuario en el grupo de su rol; la web renueva la sesión para recibirlo. Van bajo `/auth/`, así
 * que comparten el límite de solicitudes del inicio de sesión.
 */
export async function rutasCognito(app, opts) {
    const { autenticacion } = opts.ports;

    async function terminar(request, { rol, idCuenta, usuario, accion }) {
        await autenticacion.asignarGrupo({ usuario, rol });
        await registrarAuditoria({ tipoActor: rol, idActor: idCuenta, idMascota: null, accion, ip: request.ip });
        return { vinculada: true, rol };
    }

    async function vincularPrimera(roles, identidad) {
        let sinCuenta;
        for (const rol of roles) {
            try {
                const { idCuenta } = await vincularCuentaCognito({ rol, ...identidad });
                return { rol, idCuenta };
            }
            catch (error) {
                if (!(error instanceof ErrorNoEncontrado)) throw error;
                sinCuenta = error;
            }
        }
        throw sinCuenta;
    }

    app.post("/auth/cognito/vincular", async (request) => {
        const tokenAcceso = tokenBearer(request);
        const entrada = esquemaVinculo.parse(request.body);
        const { usuario, ...identidad } = await autenticacion.verificarIdentidad({ tokenAcceso, tokenIdentidad: entrada.tokenIdentidad });
        const cuenta = await vincularPrimera(entrada.rol ? [entrada.rol] : ROLES_SESION, identidad);
        return terminar(request, { ...cuenta, usuario, accion: "vincular_cognito" });
    });

    app.post("/auth/cognito/registro", async (request, reply) => {
        const tokenAcceso = tokenBearer(request);
        const { rol, tokenIdentidad: token, datos } = esquemaRegistro.parse(request.body);
        const { usuario, ...identidad } = await autenticacion.verificarIdentidad({ tokenAcceso, tokenIdentidad: token });
        const { idCuenta } = await registrarCuentaCognito(opts.ports, { rol, datos, ...identidad });
        const respuesta = await terminar(request, { rol, idCuenta, usuario, accion: "registrar_cuenta_cognito" });
        reply.code(201);
        return respuesta;
    });
}
