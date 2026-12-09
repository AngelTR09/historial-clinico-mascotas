import "../env.js";
import { randomUUID } from "node:crypto";
import { eq } from "drizzle-orm";
import { afterAll, afterEach, beforeAll, describe, expect, it } from "vitest";
import { buildApp } from "../app.js";
import { construirPuertosLocales } from "../container.js";
import { db } from "../db/client.js";
import { duenos, veterinarios } from "../db/schema.js";
import { crearDuenoAislado, crearRastreadorFixtures, crearVeterinarioAislado, limpiarFixtures } from "../test-support/fixtures.js";

const rastreador = crearRastreadorFixtures();
const puertos = construirPuertosLocales();
let app;
beforeAll(async () => {
    app = await buildApp(puertos);
});
afterAll(async () => {
    await app.close();
});
afterEach(async () => {
    await limpiarFixtures(rastreador);
});

async function encabezado(idDueno) {
    return { authorization: `Bearer ${await puertos.autenticacion.issueOwnerToken(idDueno)}` };
}
async function crearAdministrador() {
    const admin = await crearDuenoAislado(rastreador);
    await db.update(duenos).set({ esAdministrador: true }).where(eq(duenos.id, admin.id));
    return admin;
}
// Hay un solo administrador general: cada prueba que lo necesita lo toma y lo suelta (no corren a la vez en un mismo archivo).
async function crearAdministradorGeneral() {
    const general = await crearDuenoAislado(rastreador);
    await db.update(duenos).set({ esAdministrador: true, esAdministradorGeneral: true }).where(eq(duenos.id, general.id));
    return general;
}
const estadoDe = async (id) => (await db.select({ esAdministrador: duenos.esAdministrador, suspendidoEn: duenos.suspendidoEn }).from(duenos).where(eq(duenos.id, id)))[0];
const pedir = async (metodo, url, idDueno, payload) => app.inject({ method: metodo, url, headers: idDueno ? await encabezado(idDueno) : {}, payload });

describe("acceso al panel de administración", () => {
    it("exige sesión: sin token es 401", async () => {
        expect((await pedir("GET", "/admin/veterinarios")).statusCode).toBe(401);
    });

    it("un dueño que no es administrador recibe 403 en todas las rutas", async () => {
        const dueno = await crearDuenoAislado(rastreador);
        const vet = await crearVeterinarioAislado(rastreador, "pendiente");
        for (const [metodo, url, payload] of [
            ["GET", "/admin/yo"],
            ["GET", "/admin/veterinarios"],
            ["POST", `/admin/veterinarios/${vet.id}/estado`, { estado: "aprobado" }],
            ["GET", "/admin/duenos"],
            ["POST", `/admin/duenos/${dueno.id}/suspension`, { suspendido: true }],
            ["POST", `/admin/duenos/${dueno.id}/administrador`, { administrador: true }],
        ]) {
            expect((await pedir(metodo, url, dueno.id, payload)).statusCode, `${metodo} ${url}`).toBe(403);
        }
        const [intacto] = await db.select({ estado: veterinarios.estado }).from(veterinarios).where(eq(veterinarios.id, vet.id));
        expect(intacto.estado).toBe("pendiente");
    });

    it("un administrador entra", async () => {
        const admin = await crearAdministrador();
        const respuesta = await pedir("GET", "/admin/yo", admin.id);
        expect(respuesta.statusCode).toBe(200);
        expect(respuesta.json()).toEqual({ administrador: true, general: false });
    });
});

describe("veterinarios", () => {
    it("lista los pendientes primero y deja filtrar por estado", async () => {
        const admin = await crearAdministrador();
        const aprobado = await crearVeterinarioAislado(rastreador, "aprobado");
        const pendiente = await crearVeterinarioAislado(rastreador, "pendiente");
        const todos = (await pedir("GET", "/admin/veterinarios", admin.id)).json();
        const posicion = (id) => todos.findIndex((v) => v.id === id);
        expect(posicion(pendiente.id)).toBeGreaterThanOrEqual(0);
        expect(posicion(pendiente.id)).toBeLessThan(posicion(aprobado.id));
        expect(todos[0]).not.toHaveProperty("contrasenaHash");
        const soloPendientes = (await pedir("GET", "/admin/veterinarios?estado=pendiente", admin.id)).json();
        expect(soloPendientes.every((v) => v.estado === "pendiente")).toBe(true);
        expect((await pedir("GET", "/admin/veterinarios?estado=raro", admin.id)).statusCode).toBe(400);
    });

    it("aprobar un pendiente lo deja aprobado y con fecha, y rechazarlo después lo revoca", async () => {
        const admin = await crearAdministrador();
        const vet = await crearVeterinarioAislado(rastreador, "pendiente");
        const aprobado = await pedir("POST", `/admin/veterinarios/${vet.id}/estado`, admin.id, { estado: "aprobado" });
        expect(aprobado.statusCode).toBe(200);
        expect(aprobado.json()).toMatchObject({ id: vet.id, estado: "aprobado" });
        expect(aprobado.json().verificadoEn).toBeTruthy();
        const revocado = await pedir("POST", `/admin/veterinarios/${vet.id}/estado`, admin.id, { estado: "rechazado" });
        expect(revocado.json()).toMatchObject({ estado: "rechazado", verificadoEn: null });
        const [fila] = await db.select({ estado: veterinarios.estado }).from(veterinarios).where(eq(veterinarios.id, vet.id));
        expect(fila.estado).toBe("rechazado");
    });

    it("rechaza estados inválidos, ids que no son uuid y veterinarios que no existen", async () => {
        const admin = await crearAdministrador();
        const vet = await crearVeterinarioAislado(rastreador, "pendiente");
        expect((await pedir("POST", `/admin/veterinarios/${vet.id}/estado`, admin.id, { estado: "pendiente" })).statusCode).toBe(400);
        expect((await pedir("POST", "/admin/veterinarios/no-es-uuid/estado", admin.id, { estado: "aprobado" })).statusCode).toBe(400);
        expect((await pedir("POST", `/admin/veterinarios/${randomUUID()}/estado`, admin.id, { estado: "aprobado" })).statusCode).toBe(404);
    });
});

describe("dueños", () => {
    it("los lista con su cantidad de mascotas y sin documento ni teléfono", async () => {
        const admin = await crearAdministrador();
        const dueno = await crearDuenoAislado(rastreador);
        const lista = (await pedir("GET", "/admin/duenos", admin.id)).json();
        const fila = lista.find((d) => d.id === dueno.id);
        expect(fila).toMatchObject({ correo: dueno.email, mascotas: 0, suspendidoEn: null, esAdministrador: false });
        expect(Object.keys(fila).sort()).toEqual(["apellidos", "correo", "creadoEn", "esAdministrador", "esAdministradorGeneral", "id", "mascotas", "nombres", "suspendidoEn"]);
    });

    it("una cuenta suspendida recibe 403 en cualquier ruta de dueño y vuelve a funcionar al reactivarla", async () => {
        const admin = await crearAdministrador();
        const dueno = await crearDuenoAislado(rastreador);
        expect((await pedir("GET", "/pets", dueno.id)).statusCode).toBe(200);
        expect((await pedir("POST", `/admin/duenos/${dueno.id}/suspension`, admin.id, { suspendido: true })).json()).toEqual({ id: dueno.id, suspendido: true });
        const bloqueada = await pedir("GET", "/pets", dueno.id);
        expect(bloqueada.statusCode).toBe(403);
        expect(bloqueada.json().error).toMatch(/suspendida/);
        expect((await pedir("GET", "/admin/duenos", dueno.id)).statusCode).toBe(403);
        await pedir("POST", `/admin/duenos/${dueno.id}/suspension`, admin.id, { suspendido: false });
        expect((await pedir("GET", "/pets", dueno.id)).statusCode).toBe(200);
    });

    it("un administrador común no puede suspenderse a sí mismo ni a otro administrador", async () => {
        const admin = await crearAdministrador();
        const otro = await crearAdministrador();
        expect((await pedir("POST", `/admin/duenos/${admin.id}/suspension`, admin.id, { suspendido: true })).statusCode).toBe(409);
        expect((await pedir("POST", `/admin/duenos/${otro.id}/suspension`, admin.id, { suspendido: true })).statusCode).toBe(403);
        expect((await pedir("POST", `/admin/duenos/${randomUUID()}/suspension`, admin.id, { suspendido: true })).statusCode).toBe(404);
        expect((await pedir("POST", `/admin/duenos/${otro.id}/suspension`, admin.id, { suspendido: "si" })).statusCode).toBe(400);
    });
});

describe("administrador general", () => {
    it("se identifica como general y el administrador común no puede nombrar ni quitar administradores", async () => {
        const general = await crearAdministradorGeneral();
        expect((await pedir("GET", "/admin/yo", general.id)).json()).toEqual({ administrador: true, general: true });
        const comun = await crearAdministrador();
        const dueno = await crearDuenoAislado(rastreador);
        const respuesta = await pedir("POST", `/admin/duenos/${dueno.id}/administrador`, comun.id, { administrador: true });
        expect(respuesta.statusCode).toBe(403);
        expect(respuesta.json().error).toMatch(/administrador general/);
        expect((await estadoDe(dueno.id)).esAdministrador).toBe(false);
        expect((await pedir("POST", `/admin/duenos/${comun.id}/administrador`, comun.id, { administrador: false })).statusCode).toBe(403);
    });

    it("nombra administrador a un dueño y le quita el cargo; el nombrado ya entra al panel y al perder el cargo deja de entrar", async () => {
        const general = await crearAdministradorGeneral();
        const dueno = await crearDuenoAislado(rastreador);
        expect((await pedir("GET", "/admin/yo", dueno.id)).statusCode).toBe(403);
        const nombrado = await pedir("POST", `/admin/duenos/${dueno.id}/administrador`, general.id, { administrador: true });
        expect(nombrado.json()).toEqual({ id: dueno.id, administrador: true });
        expect((await pedir("GET", "/admin/yo", dueno.id)).json()).toEqual({ administrador: true, general: false });
        await pedir("POST", `/admin/duenos/${dueno.id}/administrador`, general.id, { administrador: false });
        expect((await pedir("GET", "/admin/yo", dueno.id)).statusCode).toBe(403);
        expect((await pedir("POST", `/admin/duenos/${dueno.id}/administrador`, general.id, { administrador: "si" })).statusCode).toBe(400);
        expect((await pedir("POST", `/admin/duenos/${randomUUID()}/administrador`, general.id, { administrador: true })).statusCode).toBe(404);
    });

    it("suspende y reactiva a otros administradores; el común no puede, y al general nadie lo toca", async () => {
        const general = await crearAdministradorGeneral();
        const comun = await crearAdministrador();
        const otro = await crearAdministrador();
        expect((await pedir("POST", `/admin/duenos/${otro.id}/suspension`, comun.id, { suspendido: true })).statusCode).toBe(403);
        expect((await pedir("POST", `/admin/duenos/${otro.id}/suspension`, general.id, { suspendido: true })).statusCode).toBe(200);
        expect((await pedir("GET", "/admin/yo", otro.id)).statusCode).toBe(403);
        expect((await pedir("POST", `/admin/duenos/${otro.id}/suspension`, comun.id, { suspendido: false })).statusCode).toBe(403);
        expect((await pedir("POST", `/admin/duenos/${otro.id}/suspension`, general.id, { suspendido: false })).statusCode).toBe(200);
        expect((await pedir("GET", "/admin/yo", otro.id)).statusCode).toBe(200);
        expect((await pedir("POST", `/admin/duenos/${general.id}/suspension`, comun.id, { suspendido: true })).statusCode).toBe(403);
        expect((await pedir("POST", `/admin/duenos/${general.id}/suspension`, general.id, { suspendido: true })).statusCode).toBe(409);
        expect((await estadoDe(general.id)).suspendidoEn).toBeNull();
    });

    it("no cambia su propio cargo, y no nombra a una cuenta suspendida", async () => {
        const general = await crearAdministradorGeneral();
        expect((await pedir("POST", `/admin/duenos/${general.id}/administrador`, general.id, { administrador: false })).statusCode).toBe(409);
        const suspendida = await crearDuenoAislado(rastreador);
        await pedir("POST", `/admin/duenos/${suspendida.id}/suspension`, general.id, { suspendido: true });
        expect((await pedir("POST", `/admin/duenos/${suspendida.id}/administrador`, general.id, { administrador: true })).statusCode).toBe(409);
        expect((await estadoDe(suspendida.id)).esAdministrador).toBe(false);
    });

    it("la base impide un segundo administrador general o uno que no sea administrador", async () => {
        const general = await crearAdministradorGeneral();
        const otro = await crearAdministrador();
        await expect(db.update(duenos).set({ esAdministradorGeneral: true }).where(eq(duenos.id, otro.id))).rejects.toThrow();
        const sinCargo = await crearDuenoAislado(rastreador);
        await expect(db.update(duenos).set({ esAdministradorGeneral: true }).where(eq(duenos.id, sinCargo.id))).rejects.toThrow();
        expect((await pedir("GET", "/admin/yo", general.id)).json().general).toBe(true);
    });
});
