import "../env.js";
import { eq } from "drizzle-orm";
import { afterAll, afterEach, beforeAll, describe, expect, it } from "vitest";
import { buildApp } from "../app.js";
import { construirPuertosLocales } from "../container.js";
import { db } from "../db/client.js";
import { adjuntos, mascotas } from "../db/schema.js";
import { crearDuenoYMascotaAislados, crearEventoSaludAislado, crearRastreadorFixtures, crearVeterinarioAislado, limpiarFixtures } from "../test-support/fixtures.js";
import { registrarMascota } from "../use-cases/pets/register-pet.js";
import { registrarTrabajadorCargaMasivaMascotas } from "../workers/bulk-pet-upload-worker.js";

/**
 * Regresión de seguridad: nadie puede asociar a sus datos el archivo de otra persona mandando su clave de
 * almacenamiento, porque después la API le firmaría una URL para leerlo (y la foto sale en la ficha pública).
 * No depende del OCR: la comprobación vale con `OCR_ENABLED` encendido o apagado.
 */
const rastreador = crearRastreadorFixtures();
const puertos = construirPuertosLocales();
let app;
beforeAll(async () => {
    app = await buildApp(puertos);
});
afterAll(async () => {
    await app.close();
});
const eventosConAdjuntos = [];
afterEach(async () => {
    for (const idEvento of eventosConAdjuntos.splice(0)) {
        await db.delete(adjuntos).where(eq(adjuntos.idEvento, idEvento));
    }
    await limpiarFixtures(rastreador);
});

async function dueno() {
    const datos = await crearDuenoYMascotaAislados(rastreador);
    const idEvento = await crearEventoSaludAislado(rastreador, { idMascota: datos.idMascota, idDueno: datos.idDueno });
    eventosConAdjuntos.push(idEvento);
    const headers = { authorization: `Bearer ${await puertos.autenticacion.issueOwnerToken(datos.idDueno)}` };
    return { ...datos, idEvento, headers };
}
async function claveSubida({ headers, idEvento }) {
    const respuesta = await app.inject({ method: "POST", url: "/attachments/upload-url", headers, payload: { idEvento, mime: "image/png" } });
    return respuesta.json().clave;
}
const registrar = ({ headers, idEvento }, claveS3) => app.inject({ method: "POST", url: "/attachments", headers, payload: { idEvento, claveS3, mime: "image/png", tamanoBytes: 10 } });

describe("evidencias: la clave tiene que ser del propio evento", () => {
    it("acepta la clave que la API entregó para ese evento", async () => {
        const propio = await dueno();
        expect((await registrar(propio, await claveSubida(propio))).statusCode).toBe(201);
    });

    it("rechaza la clave de la evidencia de otro dueño y no guarda nada", async () => {
        const victima = await dueno();
        const atacante = await dueno();
        const ajena = await claveSubida(victima);
        const respuesta = await registrar(atacante, ajena);
        expect(respuesta.statusCode).toBe(400);
        expect(respuesta.body).not.toContain(ajena);
        expect(await db.select().from(adjuntos).where(eq(adjuntos.idEvento, atacante.idEvento))).toEqual([]);
    });

    it.each([
        ["con una ruta que sale del evento", (a, v) => `attachments/${a.idEvento}/../${v.idEvento}/archivo`],
        ["con subcarpetas", (a) => `attachments/${a.idEvento}/otra/archivo`],
        ["que es solo el prefijo", (a) => `attachments/${a.idEvento}/`],
        ["con el nombre ..", (a) => `attachments/${a.idEvento}/..`],
        ["de la foto de una mascota", (_a, v) => `pets/${v.idMascota}/foto.jpg`],
    ])("rechaza una clave %s", async (_nombre, clave) => {
        const victima = await dueno();
        const atacante = await dueno();
        expect((await registrar(atacante, clave(atacante, victima))).statusCode).toBe(400);
    });
});

describe("foto de mascota: el alta no acepta claves del cliente", () => {
    const mascota = (claveFoto) => ({ nombre: "Prueba", especie: "perro", claveFoto });
    async function fotosGuardadas(ids) {
        rastreador.petIds.push(...ids);
        const filas = await Promise.all(ids.map((id) => db.select({ claveFoto: mascotas.claveFoto }).from(mascotas).where(eq(mascotas.id, id))));
        return filas.map(([fila]) => fila.claveFoto);
    }

    it("POST /pets ignora la clave enviada", async () => {
        const victima = await dueno();
        const atacante = await dueno();
        const respuesta = await app.inject({ method: "POST", url: "/pets", headers: atacante.headers, payload: mascota(await claveSubida(victima)) });
        expect(respuesta.statusCode).toBe(201);
        expect(respuesta.json().claveFoto).toBeNull();
        expect(await fotosGuardadas([respuesta.json().id])).toEqual([null]);
    });

    it("POST /pets/litter ignora las claves enviadas", async () => {
        const victima = await dueno();
        const atacante = await dueno();
        const respuesta = await app.inject({ method: "POST", url: "/pets/litter", headers: atacante.headers, payload: { mascotas: [mascota(await claveSubida(victima))] } });
        expect(respuesta.statusCode).toBe(201);
        expect(await fotosGuardadas(respuesta.json().map((m) => m.id))).toEqual([null]);
    });

    it("POST /vets/pets (alta por un veterinario) ignora la clave enviada", async () => {
        const victima = await dueno();
        const veterinario = await crearVeterinarioAislado(rastreador);
        const headers = { authorization: `Bearer ${await puertos.autenticacion.issueVetToken(veterinario.id)}` };
        const numeroDocumento = String(Math.floor(10000000 + Math.random() * 89999999));
        const respuesta = await app.inject({
            method: "POST",
            url: "/vets/pets",
            headers,
            payload: {
                dueno: { tipoDocumento: "DNI", numeroDocumento, nombres: "Nueva", apellidos: "Persona", correo: `vet-alta-${numeroDocumento}@example.com`, aceptaTratamientoDatos: true },
                mascota: mascota(await claveSubida(victima)),
            },
        });
        expect(respuesta.statusCode).toBe(201);
        const [creada] = await db.select({ idDueno: mascotas.idDueno }).from(mascotas).where(eq(mascotas.id, respuesta.json().idMascota));
        rastreador.ownerIds.push(creada.idDueno);
        expect(await fotosGuardadas([respuesta.json().idMascota])).toEqual([null]);
    });

    it("POST /pets/bulk (carga masiva) ignora las claves enviadas, también en el trabajo encolado", async () => {
        const victima = await dueno();
        const atacante = await dueno();
        const trabajos = [];
        let manejador;
        const cola = { enqueue: async (tema, trabajo) => void (tema === "bulk-pet-upload" && trabajos.push(trabajo)), subscribe: (_tema, fn) => (manejador = fn) };
        const conCola = await buildApp({ ...puertos, cola });
        registrarTrabajadorCargaMasivaMascotas({ ...puertos, cola, notificacion: { notify: async () => {} } });
        const clave = await claveSubida(victima);

        const respuesta = await conCola.inject({ method: "POST", url: "/pets/bulk", headers: atacante.headers, payload: { mascotas: [mascota(clave)] } });
        expect(respuesta.statusCode).toBeLessThan(300);
        expect(JSON.stringify(trabajos)).not.toContain(clave);
        await manejador(trabajos[0]);
        // Un mensaje antiguo, encolado antes de este arreglo, tampoco la guarda.
        await manejador({ idDueno: atacante.idDueno, mascotas: [mascota(clave)] });
        await conCola.close();

        const creadas = await db.select({ id: mascotas.id }).from(mascotas).where(eq(mascotas.idDueno, atacante.idDueno));
        const nuevas = creadas.map((fila) => fila.id).filter((id) => id !== atacante.idMascota);
        expect(nuevas).toHaveLength(2);
        expect(await fotosGuardadas(nuevas)).toEqual([null, null]);
    });

    it("el caso de uso tampoco la acepta", async () => {
        const atacante = await dueno();
        const creada = await registrarMascota(puertos, atacante.idDueno, mascota("pets/ajena/foto.jpg"));
        expect(await fotosGuardadas([creada.id])).toEqual([null]);
    });
});
