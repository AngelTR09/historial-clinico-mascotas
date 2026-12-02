import { AdminAddUserToGroupCommand, CognitoIdentityProviderClient } from "@aws-sdk/client-cognito-identity-provider";

// Sin límite, una llamada que no contesta dejaría colgada la solicitud (`throwOnRequestTimeout` es indispensable).
const OPCIONES_CLIENTE = { maxAttempts: 3, requestHandler: { connectionTimeout: 2000, requestTimeout: 5000, throwOnRequestTimeout: true } };

/**
 * Agrega un usuario del user pool a un grupo. Es la única operación de administración de Cognito que hace la
 * API (permiso `cognito-idp:AdminAddUserToGroup` sobre ese pool): así el token que se renueva después de
 * vincular la cuenta ya trae el grupo del rol. Repetirla no falla.
 */
export function crearAsignadorDeGrupos({ idGrupoUsuarios, cliente = new CognitoIdentityProviderClient(OPCIONES_CLIENTE) }) {
    if (!idGrupoUsuarios) {
        throw new Error("crearAsignadorDeGrupos necesita el id del user pool (COGNITO_GRUPO)");
    }
    return async function agregarAGrupo(usuario, grupo) {
        await cliente.send(new AdminAddUserToGroupCommand({ UserPoolId: idGrupoUsuarios, Username: usuario, GroupName: grupo }));
    };
}
