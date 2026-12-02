import { rolSesionSchema } from "@hcm/shared";
import { z } from "zod";
import { registrarAuditoria } from "../audit/record-audit.js";
import { tokenBearer } from "../plugins/auth.js";
import { vincularCuentaCognito } from "../use-cases/accounts/cognito-accounts.js";

const esquemaVinculo = z.object({ rol: rolSesionSchema, tokenIdentidad: z.string().min(1).max(8192) });

/**
 * Solo existe con `PROVEEDOR_AUTENTICACION=cognito`. Vincula el usuario de Cognito de la sesión (token de
 * acceso en `Authorization`) con su cuenta de dueño o veterinario, usando el correo verificado del token de
 * identidad. Va bajo `/auth/`, así que comparte el límite de solicitudes del inicio de sesión.
 */
export async function rutasCognito(app, opts) {
    app.post("/auth/cognito/vincular", async (request) => {
        const tokenAcceso = tokenBearer(request);
        const { rol, tokenIdentidad } = esquemaVinculo.parse(request.body);
        const identidad = await opts.ports.autenticacion.verificarIdentidad({ tokenAcceso, tokenIdentidad, rol });
        const { idCuenta } = await vincularCuentaCognito({ rol, ...identidad });
        await registrarAuditoria({ tipoActor: rol, idActor: idCuenta, idMascota: null, accion: "vincular_cognito", ip: request.ip });
        return { vinculada: true };
    });
}
