// @vitest-environment jsdom
// El envoltorio contra la librería real, con las respuestas de Cognito simuladas: comprueba qué se envía y dónde
// queda guardada cada sesión. No comprueba que Cognito acepte la firma SRP: eso solo se ve contra un user pool.
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { crearClienteCognito } from "./cognito-cliente";

const CONTRASENA = "Clave-Segura-2026!";
const jwt = (reclamos) => `e30.${btoa(JSON.stringify(reclamos)).replace(/=+$/, "")}.firma`;
const tokens = (marca) => {
    const exp = Math.floor(Date.now() / 1000) + 3600;
    return {
        AccessToken: jwt({ sub: "s1", exp, username: "usuario-1", origin_jti: "o", marca }),
        IdToken: jwt({ sub: "s1", exp, email: "ana@example.com", marca }),
    };
};
let peticiones;
let respuestas;
beforeEach(() => {
    localStorage.clear();
    peticiones = [];
    respuestas = {
        SignUp: () => ({ UserSub: "s1", UserConfirmed: false }),
        InitiateAuth: (cuerpo) => cuerpo.AuthFlow === "REFRESH_TOKEN_AUTH"
            ? { AuthenticationResult: tokens("renovado") }
            : { ChallengeName: "PASSWORD_VERIFIER", ChallengeParameters: { SALT: "ab".repeat(16), SRP_B: "cd".repeat(192), SECRET_BLOCK: btoa("bloque"), USER_ID_FOR_SRP: "usuario-1", USERNAME: "usuario-1" } },
        RespondToAuthChallenge: () => ({ AuthenticationResult: { ...tokens("inicial"), RefreshToken: "renovacion-1" }, ChallengeParameters: {} }),
        RevokeToken: () => ({}),
    };
    vi.stubGlobal("fetch", vi.fn(async (url, opciones) => {
        const operacion = opciones.headers["X-Amz-Target"].split(".")[1];
        const cuerpo = JSON.parse(opciones.body);
        peticiones.push({ url, operacion, cuerpo });
        const respuesta = respuestas[operacion](cuerpo);
        return { ok: !respuesta.__type, status: respuesta.__type ? 400 : 200, headers: { get: () => null }, json: async () => respuesta };
    }));
});
afterEach(() => vi.unstubAllGlobals());

const cliente = () => crearClienteCognito({ idGrupoUsuarios: "us-east-2_prueba", idCliente: "cliente-web" });
const claves = (rol) => Object.keys(localStorage).filter((clave) => clave.startsWith(`hcm.cognito.${rol}.`));

describe("cliente de Cognito", () => {
    it("el alta va al endpoint de la región del pool, con el correo como usuario", async () => {
        await cliente().registrar("ana@example.com", CONTRASENA);
        expect(peticiones[0]).toMatchObject({ url: "https://cognito-idp.us-east-2.amazonaws.com/", operacion: "SignUp", cuerpo: { ClientId: "cliente-web", Username: "ana@example.com", UserAttributes: [{ Name: "email", Value: "ana@example.com" }] } });
    });

    it("entra por SRP sin enviar la contraseña y no guarda nada hasta saber el rol", async () => {
        const sesion = await cliente().entrar("Ana@Example.com", CONTRASENA);
        expect(peticiones.map((p) => p.operacion)).toEqual(["InitiateAuth", "RespondToAuthChallenge"]);
        expect(peticiones[0].cuerpo.AuthFlow).toBe("USER_SRP_AUTH");
        expect(JSON.stringify(peticiones)).not.toContain(CONTRASENA);
        expect(sesion.acceso).toBeTruthy();
        expect(localStorage.length).toBe(0);
    });

    it("cada rol guarda su sesión aparte, la renueva con su token y al salir la revoca y la borra", async () => {
        const c = cliente();
        const sesion = await c.entrar("ana@example.com", CONTRASENA);
        await sesion.renovar();
        sesion.guardar("dueno");
        expect(claves("dueno").length).toBeGreaterThan(0);
        expect(claves("veterinario")).toEqual([]);

        peticiones.length = 0;
        const nuevo = await c.renovar("dueno");
        expect(JSON.parse(atob(nuevo.split(".")[1])).marca).toBe("renovado");
        expect(peticiones[0].cuerpo).toMatchObject({ AuthFlow: "REFRESH_TOKEN_AUTH", AuthParameters: { REFRESH_TOKEN: "renovacion-1" } });

        localStorage.setItem("hcm.cognito.veterinario.x", "no se toca");
        peticiones.length = 0;
        await c.salir("dueno");
        expect(peticiones.at(-1)).toMatchObject({ operacion: "RevokeToken", cuerpo: { Token: "renovacion-1" } });
        expect(claves("dueno")).toEqual([]);
        expect(claves("veterinario")).toEqual(["hcm.cognito.veterinario.x"]);
    });

    it("sin sesión guardada no hay nada que renovar", async () => {
        await expect(cliente().renovar("dueno")).rejects.toMatchObject({ code: "SinSesion" });
        expect(peticiones).toEqual([]);
    });

    it("un rechazo de Cognito llega con su código", async () => {
        respuestas.InitiateAuth = () => ({ __type: "NotAuthorizedException", message: "Incorrect username or password." });
        await expect(cliente().entrar("ana@example.com", "mala")).rejects.toMatchObject({ code: "NotAuthorizedException" });
    });
});
