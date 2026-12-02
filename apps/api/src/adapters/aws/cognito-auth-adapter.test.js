import { exportJWK, generateKeyPair, createLocalJWKSet, SignJWT } from "jose";
import { beforeAll, describe, expect, it, vi } from "vitest";
import { ErrorNoAutorizado, ErrorServicioNoDisponible } from "../../domain/errors.js";
import { AdaptadorAutenticacionCognito } from "./cognito-auth-adapter.js";

const EMISOR = "https://cognito-idp.us-east-2.amazonaws.com/us-east-2_prueba";
const CLIENTE = "cliente-web";
const accesoVeterinario = {
    issueVetPetAccessToken: async (idVeterinario, idMascota) => ({ token: `${idVeterinario}:${idMascota}`, expiraEn: "2026-01-01T00:00:00.000Z" }),
    verifyVetPetAccessToken: async () => ({ idVeterinario: "v", idMascota: "m" }),
};

let privada;
let ajena;
let claves;
beforeAll(async () => {
    const par = await generateKeyPair("RS256");
    privada = par.privateKey;
    ajena = (await generateKeyPair("RS256")).privateKey;
    claves = createLocalJWKSet({ keys: [{ ...(await exportJWK(par.publicKey)), kid: "k1", alg: "RS256" }] });
});

function firmar(claims, { clave = privada, emisor = EMISOR, vence = "5m", audiencia } = {}) {
    const token = new SignJWT(claims).setProtectedHeader({ alg: "RS256", kid: "k1" }).setIssuer(emisor).setIssuedAt().setExpirationTime(vence);
    if (audiencia) token.setAudience(audiencia);
    return token.sign(clave);
}
const acceso = (extra = {}, opciones) => firmar({ sub: "sub-1", token_use: "access", client_id: CLIENTE, "cognito:groups": ["duenos"], ...extra }, opciones);
const identidad = (extra = {}, opciones = {}) => firmar({ sub: "sub-1", token_use: "id", email: "a@example.com", email_verified: true, ...extra }, { audiencia: CLIENTE, ...opciones });
function adaptador({ buscarCuenta = async () => "cuenta-1", jwks = claves, agregarAGrupo = async () => {} } = {}) {
    return new AdaptadorAutenticacionCognito({ emisor: EMISOR, idCliente: CLIENTE, idGrupoUsuarios: "us-east-2_prueba", agregarAGrupo, buscarCuenta, accesoVeterinario, claves: jwks });
}

describe("AdaptadorAutenticacionCognito", () => {
    it("acepta un token de acceso válido y devuelve la cuenta vinculada al sub", async () => {
        const consultas = [];
        const auth = adaptador({ buscarCuenta: async (rol, sub) => (consultas.push([rol, sub]), "dueno-7") });
        expect(await auth.verifyOwnerToken(await acceso())).toEqual({ idDueno: "dueno-7" });
        expect(consultas).toEqual([["dueno", "sub-1"]]);
    });

    it("el veterinario entra con su grupo", async () => {
        const auth = adaptador({ buscarCuenta: async () => "vet-3" });
        expect(await auth.verifyVetToken(await acceso({ "cognito:groups": ["veterinarios"] }))).toEqual({ idVeterinario: "vet-3" });
    });

    it.each([
        ["firmado con otra clave", () => acceso({}, { clave: ajena })],
        ["de otro emisor", () => acceso({}, { emisor: "https://cognito-idp.us-east-2.amazonaws.com/otro" })],
        ["vencido", () => acceso({}, { vence: Math.floor(Date.now() / 1000) - 60 })],
        ["de identidad usado como acceso", () => identidad()],
        ["de otro cliente", () => acceso({ client_id: "otro" })],
        ["sin el grupo del rol", () => acceso({ "cognito:groups": ["veterinarios"] })],
        ["sin grupos", () => acceso({ "cognito:groups": undefined })],
        ["mal formado", async () => "no-es-un-jwt"],
    ])("rechaza un token %s", async (_nombre, crear) => {
        await expect(adaptador().verifyOwnerToken(await crear())).rejects.toBeInstanceOf(ErrorNoAutorizado);
    });

    it("rechaza un token HS256 firmado con texto conocido", async () => {
        const falso = await new SignJWT({ sub: "sub-1", token_use: "access", client_id: CLIENTE }).setProtectedHeader({ alg: "HS256" }).setIssuer(EMISOR).setExpirationTime("5m").sign(new TextEncoder().encode("secreto-de-prueba-largo-123456"));
        await expect(adaptador().verifyOwnerToken(falso)).rejects.toBeInstanceOf(ErrorNoAutorizado);
    });

    it("un usuario sin cuenta vinculada no entra", async () => {
        await expect(adaptador({ buscarCuenta: async () => null }).verifyOwnerToken(await acceso())).rejects.toBeInstanceOf(ErrorNoAutorizado);
    });

    it("si no se pueden traer las claves responde 503, no 401", async () => {
        vi.spyOn(console, "error").mockImplementation(() => {});
        const sinRed = async () => { throw new TypeError("fetch failed"); };
        await expect(adaptador({ jwks: sinRed }).verifyOwnerToken(await acceso())).rejects.toBeInstanceOf(ErrorServicioNoDisponible);
        const lento = async () => { throw Object.assign(new Error("request timed out"), { code: "ERR_JWKS_TIMEOUT" }); };
        await expect(adaptador({ jwks: lento }).verifyOwnerToken(await acceso())).rejects.toBeInstanceOf(ErrorServicioNoDisponible);
        vi.restoreAllMocks();
    });

    it("si la base no responde al buscar la cuenta, 503", async () => {
        vi.spyOn(console, "error").mockImplementation(() => {});
        const auth = adaptador({ buscarCuenta: async () => { throw new Error("conexión rechazada"); } });
        await expect(auth.verifyOwnerToken(await acceso())).rejects.toBeInstanceOf(ErrorServicioNoDisponible);
        vi.restoreAllMocks();
    });

    it("verificarIdentidad entrega sub y correo cuando los dos tokens son del mismo usuario", async () => {
        const datos = await adaptador().verificarIdentidad({ tokenAcceso: await acceso(), tokenIdentidad: await identidad() });
        expect(datos).toEqual({ sub: "sub-1", correo: "a@example.com", usuario: "sub-1" });
    });

    it.each([
        ["de otro usuario", { sub: "sub-2" }, {}],
        ["con el correo sin verificar", { email_verified: false }, {}],
        ["sin correo", { email: undefined }, {}],
        ["para otro cliente", {}, { audiencia: "otro" }],
    ])("verificarIdentidad rechaza un token de identidad %s", async (_nombre, extra, opciones) => {
        const pedido = adaptador().verificarIdentidad({ tokenAcceso: await acceso(), tokenIdentidad: await identidad(extra, opciones) });
        await expect(pedido).rejects.toBeInstanceOf(ErrorNoAutorizado);
    });

    it("para vincular no exige grupo (todavía no lo tiene) y entrega el nombre de usuario de Cognito", async () => {
        const tokenAcceso = await acceso({ "cognito:groups": undefined, username: "usuario-7" });
        const datos = await adaptador().verificarIdentidad({ tokenAcceso, tokenIdentidad: await identidad() });
        expect(datos.usuario).toBe("usuario-7");
        await expect(adaptador().verifyOwnerToken(tokenAcceso)).rejects.toBeInstanceOf(ErrorNoAutorizado);
    });

    it.each([
        ["de otro cliente", () => acceso({ client_id: "otro" })],
        ["que en realidad es de identidad", () => identidad()],
        ["firmado con otra clave", () => acceso({}, { clave: ajena })],
    ])("verificarIdentidad rechaza un token de acceso %s", async (_nombre, crear) => {
        const pedido = adaptador().verificarIdentidad({ tokenAcceso: await crear(), tokenIdentidad: await identidad() });
        await expect(pedido).rejects.toBeInstanceOf(ErrorNoAutorizado);
    });

    it("asigna el grupo que corresponde al rol, y si Cognito falla responde 503", async () => {
        const llamadas = [];
        const auth = adaptador({ agregarAGrupo: async (...args) => void llamadas.push(args) });
        await auth.asignarGrupo({ usuario: "u1", rol: "dueno" });
        await auth.asignarGrupo({ usuario: "u2", rol: "veterinario" });
        expect(llamadas).toEqual([["u1", "duenos"], ["u2", "veterinarios"]]);

        vi.spyOn(console, "error").mockImplementation(() => {});
        const roto = adaptador({ agregarAGrupo: async () => { throw new Error("AccessDenied"); } });
        await expect(roto.asignarGrupo({ usuario: "u1", rol: "dueno" })).rejects.toBeInstanceOf(ErrorServicioNoDisponible);
        vi.restoreAllMocks();
    });

    it("publica para la web solo identificadores públicos", () => {
        expect(adaptador().configuracionWeb()).toEqual({ proveedor: "cognito", idGrupoUsuarios: "us-east-2_prueba", idCliente: CLIENTE });
    });

    it("no emite sesiones propias, pero sí el acceso acotado a una mascota (RN 10)", async () => {
        await expect(adaptador().issueOwnerToken("d")).rejects.toThrow(/Cognito/);
        await expect(adaptador().issueVetToken("v")).rejects.toThrow(/Cognito/);
        expect((await adaptador().issueVetPetAccessToken("v1", "m1")).token).toBe("v1:m1");
    });

    it("sin configuración no arranca", () => {
        expect(() => new AdaptadorAutenticacionCognito({ emisor: EMISOR })).toThrow();
    });
});
