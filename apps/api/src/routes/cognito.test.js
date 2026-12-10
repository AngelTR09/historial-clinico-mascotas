import "../env.js";
import { randomUUID } from "node:crypto";
import { eq } from "drizzle-orm";
import { exportJWK, generateKeyPair, createLocalJWKSet, SignJWT } from "jose";
import { afterAll, afterEach, beforeAll, describe, expect, it } from "vitest";
import { AdaptadorAutenticacionCognito } from "../adapters/aws/cognito-auth-adapter.js";
import { AdaptadorAutenticacionJwtLocal } from "../adapters/local/local-jwt-auth-adapter.js";
import { buildApp } from "../app.js";
import { construirPuertosLocales } from "../container.js";
import { hashContrasena, verificarContrasena } from "../crypto/password.js";
import { hmacWithPepper } from "../crypto/symmetric.js";
import { db } from "../db/client.js";
import { duenos, verificacionesCorreo, veterinarios } from "../db/schema.js";
import { crearDuenoYMascotaAislados, crearRastreadorFixtures, limpiarFixtures } from "../test-support/fixtures.js";
import { buscarCuentaPorSub } from "../use-cases/accounts/cognito-accounts.js";

const EMISOR = "https://cognito-idp.us-east-2.amazonaws.com/us-east-2_prueba";
const CLIENTE = "cliente-web";

let app;
let privada;
const grupos = [];
const codigos = [];
beforeAll(async () => {
    const par = await generateKeyPair("RS256");
    privada = par.privateKey;
    const claves = createLocalJWKSet({ keys: [{ ...(await exportJWK(par.publicKey)), kid: "k1", alg: "RS256" }] });
    const autenticacion = new AdaptadorAutenticacionCognito({ emisor: EMISOR, idCliente: CLIENTE, buscarCuenta: buscarCuentaPorSub, accesoVeterinario: new AdaptadorAutenticacionJwtLocal(), claves, idGrupoUsuarios: "us-east-2_prueba", agregarAGrupo: async (usuario, grupo) => void grupos.push([usuario, grupo]) });
    app = await buildApp({ ...construirPuertosLocales(), autenticacion, notificacion: { notify: async (n) => void codigos.push(n) } }, { limiteAutenticacionPorMinuto: 1000 });
});
afterAll(async () => {
    await app.close();
});
const rastreador = crearRastreadorFixtures();
afterEach(async () => {
    grupos.length = 0;
    codigos.length = 0;
    await limpiarFixtures(rastreador);
});

function firmar(claims, audiencia) {
    const token = new SignJWT(claims).setProtectedHeader({ alg: "RS256", kid: "k1" }).setIssuer(EMISOR).setExpirationTime("5m");
    if (audiencia) token.setAudience(audiencia);
    return token.sign(privada);
}
async function sesion(sub, correo, grupo = "duenos") {
    return {
        acceso: await firmar({ sub, token_use: "access", client_id: CLIENTE, ...(grupo ? { "cognito:groups": [grupo] } : {}) }),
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

const documento = () => String(Math.floor(10000000 + Math.random() * 89999999));
const datosDueno = (cambios = {}) => ({ tipoDocumento: "DNI", numeroDocumento: documento(), nombres: "Ana", apellidos: "Torres", aceptaTratamientoDatos: true, ...cambios });
const datosVeterinario = (cambios = {}) => ({ pais: "PE", autoridadEmisora: "CMVP", numeroLicencia: "CMVP-123", ...cambios });
const pedirRegistro = ({ acceso, identidad }, rol, datos) => app.inject({ method: "POST", url: "/auth/cognito/registro", headers: { authorization: `Bearer ${acceso}` }, payload: { rol, tokenIdentidad: identidad, datos } });
const vincularSinRol = ({ acceso, identidad }) => app.inject({ method: "POST", url: "/auth/cognito/vincular", headers: { authorization: `Bearer ${acceso}` }, payload: { tokenIdentidad: identidad } });
const duenoPorCorreo = async (correo) => (await db.select().from(duenos).where(eq(duenos.correo, correo)))[0];
const nuevoCorreo = () => `cognito-${randomUUID()}@example.com`;

describe("vinculación y grupo", () => {
    it("un usuario recién confirmado, sin grupo, se vincula y queda en el grupo de su rol", async () => {
        const { correo } = await duenoConCuenta();
        const sub = randomUUID();
        const respuesta = await vincularSinRol(await sesion(sub, correo, null));
        expect(respuesta.json()).toEqual({ vinculada: true, rol: "dueno" });
        expect(grupos).toEqual([[sub, "duenos"]]);
        // El token sin grupo no abre nada: hace falta el que se renueva después.
        expect((await listarMascotas((await sesion(sub, correo, null)).acceso)).statusCode).toBe(401);
        expect((await listarMascotas((await sesion(sub, correo)).acceso)).statusCode).toBe(200);
    });

    it("sin cuenta con ese correo responde 404 y no asigna ningún grupo", async () => {
        const respuesta = await vincularSinRol(await sesion(randomUUID(), nuevoCorreo(), null));
        expect(respuesta.statusCode).toBe(404);
        expect(grupos).toEqual([]);
    });

    it("pedir un rol que no tiene cuenta no vincula ni agrupa", async () => {
        const { correo } = await duenoConCuenta();
        const tokens = await sesion(randomUUID(), correo, null);
        const respuesta = await app.inject({ method: "POST", url: "/auth/cognito/vincular", headers: { authorization: `Bearer ${tokens.acceso}` }, payload: { rol: "veterinario", tokenIdentidad: tokens.identidad } });
        expect(respuesta.statusCode).toBe(404);
        expect(grupos).toEqual([]);
    });
});

describe("alta con el correo ya comprobado por Cognito", () => {
    it("crea el dueño activo y vinculado, con el correo del token y sin enviar código", async () => {
        const correo = nuevoCorreo();
        const sub = randomUUID();
        const tokens = await sesion(sub, correo, null);
        const respuesta = await pedirRegistro(tokens, "dueno", datosDueno({ correo: "otro@example.com", contrasena: "Clave-Del-Navegador-1!" }));
        expect(respuesta.statusCode).toBe(201);
        const cuenta = await duenoPorCorreo(correo);
        rastreador.ownerIds.push(cuenta.id);
        expect(cuenta.cognitoSub).toBe(sub);
        expect(cuenta.correoVerificadoEn).toBeTruthy();
        expect(await duenoPorCorreo("otro@example.com")).toBeUndefined();
        // Ni la contraseña que mande el navegador ni ninguna conocida abre la cuenta.
        expect(await verificarContrasena("Clave-Del-Navegador-1!", cuenta.contrasenaHash)).toBe(false);
        expect(codigos).toEqual([]);
        expect(grupos).toEqual([[sub, "duenos"]]);
        expect((await listarMascotas((await sesion(sub, correo)).acceso)).statusCode).toBe(200);
        // Repetirlo no crea otra cuenta.
        expect((await pedirRegistro(tokens, "dueno", datosDueno())).statusCode).toBe(201);
        expect(await db.select().from(duenos).where(eq(duenos.correo, correo))).toHaveLength(1);
    });

    it("crea el veterinario pendiente de aprobación", async () => {
        const correo = nuevoCorreo();
        const sub = randomUUID();
        const respuesta = await pedirRegistro(await sesion(sub, correo, null), "veterinario", datosVeterinario({ estado: "aprobado" }));
        expect(respuesta.statusCode).toBe(201);
        const [cuenta] = await db.select().from(veterinarios).where(eq(veterinarios.correo, correo));
        rastreador.vetIds.push(cuenta.id);
        expect(cuenta).toMatchObject({ estado: "pendiente", cognitoSub: sub });
        expect(grupos).toEqual([[sub, "veterinarios"]]);
    });

    it("reclama la cuenta que registró un veterinario y conserva sus datos", async () => {
        const correo = nuevoCorreo();
        const numeroDocumento = documento();
        const { idDueno } = await crearDuenoYMascotaAislados(rastreador);
        await db.update(duenos).set({ correo, hmacDocumento: hmacWithPepper(numeroDocumento), nombres: "Registrada", contrasenaHash: null }).where(eq(duenos.id, idDueno));
        const sub = randomUUID();
        const respuesta = await pedirRegistro(await sesion(sub, correo.toUpperCase(), null), "dueno", datosDueno({ numeroDocumento, nombres: "Otra" }));
        expect(respuesta.statusCode).toBe(201);
        const cuenta = await duenoPorCorreo(correo);
        expect(cuenta).toMatchObject({ id: idDueno, cognitoSub: sub, nombres: "Registrada" });
        expect((await listarMascotas((await sesion(sub, correo)).acceso)).json()).toHaveLength(1);
    });

    it("con otro correo no puede reclamar la cuenta de ese documento", async () => {
        const numeroDocumento = documento();
        const { idDueno } = await crearDuenoYMascotaAislados(rastreador);
        await db.update(duenos).set({ hmacDocumento: hmacWithPepper(numeroDocumento), contrasenaHash: null }).where(eq(duenos.id, idDueno));
        const respuesta = await pedirRegistro(await sesion(randomUUID(), nuevoCorreo(), null), "dueno", datosDueno({ numeroDocumento }));
        expect(respuesta.statusCode).toBe(409);
        expect(grupos).toEqual([]);
    });

    it("completa un alta local a medias y anula la contraseña y los códigos de quien la empezó", async () => {
        const correo = nuevoCorreo();
        const numeroDocumento = documento();
        const { idDueno } = await crearDuenoYMascotaAislados(rastreador);
        const hashAjeno = await hashContrasena("Clave-De-Otra-Persona-1!");
        await db.update(duenos).set({ correo, hmacDocumento: hmacWithPepper(numeroDocumento), contrasenaHash: hashAjeno, correoVerificadoEn: null }).where(eq(duenos.id, idDueno));
        await db.insert(verificacionesCorreo).values({ idDueno, hashCodigo: "x", contrasenaPendienteHash: hashAjeno, venceEn: new Date(Date.now() + 60_000) });

        const respuesta = await pedirRegistro(await sesion(randomUUID(), correo, null), "dueno", datosDueno({ numeroDocumento, nombres: "Dueña" }));
        expect(respuesta.statusCode).toBe(201);
        const cuenta = await duenoPorCorreo(correo);
        expect(cuenta.nombres).toBe("Dueña");
        expect(await verificarContrasena("Clave-De-Otra-Persona-1!", cuenta.contrasenaHash)).toBe(false);
        const pendientes = await db.select().from(verificacionesCorreo).where(eq(verificacionesCorreo.idDueno, idDueno));
        expect(pendientes.every((fila) => fila.consumidoEn)).toBe(true);
        await db.delete(verificacionesCorreo).where(eq(verificacionesCorreo.idDueno, idDueno));
    });

    it("no toma una cuenta que ya está activada y vinculada a otro usuario", async () => {
        const { correo, idDueno } = await duenoConCuenta();
        await db.update(duenos).set({ cognitoSub: randomUUID() }).where(eq(duenos.id, idDueno));
        const respuesta = await pedirRegistro(await sesion(randomUUID(), correo, null), "dueno", datosDueno());
        expect(respuesta.statusCode).toBe(409);
    });

    it("no reemplaza los datos de un veterinario ya aprobado aunque no haya verificado el correo", async () => {
        const correo = nuevoCorreo();
        const [cuenta] = await db.insert(veterinarios).values({ subUsuario: randomUUID(), pais: "PE", autoridadEmisora: "CMVP", numeroLicencia: "CMVP-1", estado: "aprobado", correo, contrasenaHash: "hash-de-prueba" }).returning();
        rastreador.vetIds.push(cuenta.id);
        const respuesta = await pedirRegistro(await sesion(randomUUID(), correo, null), "veterinario", datosVeterinario({ numeroLicencia: "CMVP-999" }));
        expect(respuesta.statusCode).toBe(409);
        const [despues] = await db.select().from(veterinarios).where(eq(veterinarios.id, cuenta.id));
        expect(despues).toMatchObject({ numeroLicencia: "CMVP-1", cognitoSub: null });
    });

    it("datos incompletos o sin consentimiento: 400 y no se crea nada", async () => {
        const correo = nuevoCorreo();
        const respuesta = await pedirRegistro(await sesion(randomUUID(), correo, null), "dueno", datosDueno({ aceptaTratamientoDatos: false }));
        expect(respuesta.statusCode).toBe(400);
        expect(await duenoPorCorreo(correo)).toBeUndefined();
    });

    it("sin token o con un token de identidad de otro usuario: 401", async () => {
        const mio = await sesion(randomUUID(), nuevoCorreo(), null);
        const ajeno = await sesion(randomUUID(), nuevoCorreo(), null);
        expect((await app.inject({ method: "POST", url: "/auth/cognito/registro", payload: {} })).statusCode).toBe(401);
        expect((await pedirRegistro({ acceso: mio.acceso, identidad: ajeno.identidad }, "dueno", datosDueno())).statusCode).toBe(401);
    });
});

describe("con Cognito el inicio de sesión propio queda cerrado", () => {
    it.each([
        ["/auth/login", { correo: "a@example.com", contrasena: "Clave-Segura-2026!" }],
        ["/auth/verify", { rol: "dueno", correo: "a@example.com", codigo: "123456" }],
        ["/auth/resend-code", { rol: "dueno", correo: "a@example.com" }],
        ["/auth/forgot-password", { correo: "a@example.com" }],
        ["/auth/reset-password", { correo: "a@example.com", codigo: "123456", contrasenaNueva: "Clave-Segura-2026!" }],
        ["/owners", {}],
        ["/vets", {}],
    ])("POST %s responde 409", async (url, payload) => {
        const respuesta = await app.inject({ method: "POST", url, payload });
        expect(respuesta.statusCode).toBe(409);
        expect(codigos).toEqual([]);
    });

    it("GET /config dice a la web con qué user pool iniciar sesión; en local dice que es local", async () => {
        const conCognito = await app.inject({ method: "GET", url: "/config" });
        expect(conCognito.json()).toEqual({ autenticacion: { proveedor: "cognito", idGrupoUsuarios: "us-east-2_prueba", idCliente: CLIENTE } });
        expect(conCognito.headers["cache-control"]).toBe("no-store");
        const local = await buildApp(construirPuertosLocales());
        expect((await local.inject({ method: "GET", url: "/config" })).json()).toEqual({ autenticacion: { proveedor: "local" } });
        await local.close();
    });
});
