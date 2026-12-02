import "../env.js";
import { randomUUID } from "node:crypto";
import { eq } from "drizzle-orm";
import { afterEach, describe, expect, it } from "vitest";
import { AdaptadorColaEnMemoria } from "../adapters/local/in-memory-queue-adapter.js";
import { db } from "../db/client.js";
import { mascotas, registroAuditoria } from "../db/schema.js";
import { limpiarFixtures, crearRastreadorFixtures, crearDuenoAislado } from "../test-support/fixtures.js";
import { idDeMascotaDelLote, registrarTrabajadorCargaMasivaMascotas } from "./bulk-pet-upload-worker.js";
function esperar(ms) {
    return new Promise((resolve) => setTimeout(resolve, ms));
}
function puertosFalsos() {
    const notificados = [];
    const cola = new AdaptadorColaEnMemoria();
    const ports = {
        cola,
        notificacion: {
            notify: async (input) => {
                notificados.push(input);
            },
        },
    };
    return { ports, notificados };
}
const rastreador = crearRastreadorFixtures();
afterEach(async () => {
    await limpiarFixtures(rastreador);
});
describe("registrarTrabajadorCargaMasivaMascotas", () => {
    it("crea cada mascota del lote y notifica al dueño con el resultado", async () => {
        const owner = await crearDuenoAislado(rastreador);
        const { ports, notificados } = puertosFalsos();
        registrarTrabajadorCargaMasivaMascotas(ports);
        const inputs = Array.from({ length: 5 }, (_, i) => ({ nombre: `Albergue${i}`, especie: "perro" }));
        ports.cola.enqueue("bulk-pet-upload", { idDueno: owner.id, mascotas: inputs });
        await esperar(300);
        const filas = await db.select().from(mascotas).where(eq(mascotas.idDueno, owner.id));
        rastreador.petIds.push(...filas.map((r) => r.id));
        expect(filas).toHaveLength(5);
        expect(notificados).toHaveLength(1);
        expect(notificados[0]?.to).toBe(owner.email);
        expect(notificados[0]?.data).toMatchObject({ total: 5, exitosas: 5, fallidas: 0 });
    });
});

describe("carga masiva: reintentos del mismo lote (SQS entrega al menos una vez)", () => {
    /** Ejecuta el manejador esperándolo, como hace la Lambda. */
    function manejadorDe(ports) {
        let manejador;
        registrarTrabajadorCargaMasivaMascotas({ ...ports, cola: { ...ports.cola, enqueue: () => { }, subscribe: (_tema, fn) => (manejador = fn) } });
        return manejador;
    }

    it("repetir el lote no duplica mascotas ni auditorías", async () => {
        const owner = await crearDuenoAislado(rastreador);
        const { ports, notificados } = puertosFalsos();
        const manejador = manejadorDe(ports);
        const trabajo = { idTrabajo: randomUUID(), idDueno: owner.id, mascotas: [{ nombre: "Uno", especie: "perro" }, { nombre: "Dos", especie: "gato" }] };
        await manejador(trabajo);
        await manejador(trabajo);
        const filas = await db.select().from(mascotas).where(eq(mascotas.idDueno, owner.id));
        rastreador.petIds.push(...filas.map((r) => r.id));
        expect(filas.map((f) => f.id).sort()).toEqual([idDeMascotaDelLote(trabajo.idTrabajo, 0), idDeMascotaDelLote(trabajo.idTrabajo, 1)].sort());
        const auditorias = await db.select().from(registroAuditoria).where(eq(registroAuditoria.idMascota, filas[0].id));
        expect(auditorias.filter((a) => a.accion === "crear_mascota")).toHaveLength(1);
        expect(notificados.at(-1).data).toMatchObject({ total: 2, exitosas: 2, fallidas: 0 });
    });

    it("si el aviso final falla, el reintento solo vuelve a avisar", async () => {
        const owner = await crearDuenoAislado(rastreador);
        let intentos = 0;
        const cola = new AdaptadorColaEnMemoria();
        const manejador = manejadorDe({ cola, notificacion: { notify: async () => { if (intentos++ === 0) throw new Error("correo caído"); } } });
        const trabajo = { idTrabajo: randomUUID(), idDueno: owner.id, mascotas: [{ nombre: "Sola", especie: "perro" }] };
        await expect(manejador(trabajo)).rejects.toThrow("correo caído");
        await manejador(trabajo);
        const filas = await db.select().from(mascotas).where(eq(mascotas.idDueno, owner.id));
        rastreador.petIds.push(...filas.map((r) => r.id));
        expect(filas).toHaveLength(1);
        expect(intentos).toBe(2);
    });
});
