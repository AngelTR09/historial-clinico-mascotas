import "../env.js";
import { randomUUID } from "node:crypto";
import { eq } from "drizzle-orm";
import { exportJWK, generateKeyPair, createLocalJWKSet, SignJWT } from "jose";
import { afterAll, afterEach, beforeAll, describe, expect, it } from "vitest";
import { AdaptadorAutenticacionCognito } from "../adapters/aws/cognito-auth-adapter.js";
import { AdaptadorAutenticacionJwtLocal } from "../adapters/local/local-jwt-auth-adapter.js";
import { buildApp } from "../app.js";
import { construirPuertosLocales } from "../container.js";
import { db } from "../db/client.js";
import { duenos } from "../db/schema.js";
import { crearDuenoYMascotaAislados, crearRastreadorFixtures, limpiarFixtures } from "../test-support/fixtures.js";
import { buscarCuentaPorSub } from "../use-cases/accounts/cognito-accounts.js";

const EMISOR = "https://cognito-idp.us-east-2.amazonaws.com/us-east-2_prueba";
const CLIENTE = "cliente-web";

let app;
let privada;
beforeAll(async () => {
    const par = await generateKeyPair("RS256");
    privada = par.privateKey;
    const claves = createLocalJWKSet({ keys: [{ ...(await exportJWK(par.publicKey)), kid: "k1", alg: "RS256" }] });
    const autenticacion = new AdaptadorAutenticacionCognito({ emisor: EMISOR, idCliente: CLIENTE, buscarCuenta: buscarCuentaPorSub, accesoVeterinario: new AdaptadorAutenticacionJwtLocal(), claves });
    app = await buildApp({ ...construirPuertosLocales(), autenticacion }, { limiteAutenticacionPorMinuto: 1000 });
});
afterAll(async () => {
    await app.close();
});
const rastreador = crearRastreadorFixtures();
afterEach(async () => {
    await limpiarFixtures(rastreador);
});

function firmar(claims, audiencia) {
    const token = new SignJWT(claims).setProtectedHeader({ alg: "RS256", kid: "k1" }).setIssuer(EMISOR).setExpirationTime("5m");
    if (audiencia) token.setAudience(audiencia);
    return token.sign(privada);
}
async function sesion(sub, correo) {
    return {
        acceso: await firmar({ sub, token_use: "access", client_id: CLIENTE, "cognito:groups": ["duenos"] }),
        identidad: await firmar({ sub, token_use: "id", email: correo, email_verified: true }, CLIENTE),
    };
}
/** Un dueño con cuenta de inicio de sesión: contraseña y correo verificado. */
async function duenoConCuenta({ verificado = true } = {}) {
    const { idDueno } = await crearDuenoYMascotaAislados(rastreador);
    const correo = `cognito-${randomUUID()}@example.com`;
    await db.update(duenos).set({ correo, contrasenaHash: "hash-de-prueba", correoVerificadoEn: verificado ? new Date() : null }).where(eq(duenos.id, idDueno));
    return { idDueno, correo };
}
const vincular = ({ acceso, identidad }) => app.inject({ method: "POST", url: "/auth/cognito/vincular", headers: { authorization: `Bearer ${acceso}` }, payload: { rol: "dueno", tokenIdentidad: identidad } });
const listarMascotas = (acceso) => app.inject({ method: "GET", url: "/pets", headers: { authorization: `Bearer ${acceso}` } });

describe("sesión con Cognito", () => {
    it("sin vincular no entra; después de vincular ve sus mascotas", async () => {
        const { correo } = await duenoConCuenta();
        const tokens = await sesion(randomUUID(), correo.toUpperCase());
        expect((await listarMascotas(tokens.acceso)).statusCode).toBe(401);
        expect((await vincular(tokens)).statusCode).toBe(200);
        const respuesta = await listarMascotas(tokens.acceso);
        expect(respuesta.statusCode).toBe(200);
        expect(respuesta.json()).toHaveLength(1);
    });

    it("vincular dos veces el mismo usuario no falla; otro usuario no puede quitarle la cuenta", async () => {
        const { correo } = await duenoConCuenta();
        const primero = await sesion(randomUUID(), correo);
        expect((await vincular(primero)).statusCode).toBe(200);
        expect((await vincular(primero)).statusCode).toBe(200);
        expect((await vincular(await sesion(randomUUID(), correo))).statusCode).toBe(409);
    });

    it("un usuario ya vinculado no puede vincular una segunda cuenta", async () => {
        const a = await duenoConCuenta();
        const b = await duenoConCuenta();
        const sub = randomUUID();
        expect((await vincular(await sesion(sub, a.correo))).statusCode).toBe(200);
        expect((await vincular(await sesion(sub, b.correo))).statusCode).toBe(409);
    });

    it("una cuenta que no verificó su correo no se puede vincular", async () => {
        const { correo } = await duenoConCuenta({ verificado: false });
        expect((await vincular(await sesion(randomUUID(), correo))).statusCode).toBe(404);
    });

    it("un token de la sesión local ya no sirve", async () => {
        const { idDueno } = await duenoConCuenta();
        const local = await new AdaptadorAutenticacionJwtLocal().issueOwnerToken(idDueno);
        expect((await listarMascotas(local)).statusCode).toBe(401);
    });

    it("la ruta de vinculación exige sesión y no existe con la autenticación local", async () => {
        const sinToken = await app.inject({ method: "POST", url: "/auth/cognito/vincular", payload: { rol: "dueno", tokenIdentidad: "x" } });
        expect(sinToken.statusCode).toBe(401);
        const local = await buildApp(construirPuertosLocales());
        const respuesta = await local.inject({ method: "POST", url: "/auth/cognito/vincular", payload: {} });
        expect(respuesta.statusCode).toBe(404);
        await local.close();
    });
});
