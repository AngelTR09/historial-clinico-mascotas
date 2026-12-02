import "../../env.js";
import { describe, expect, it } from "vitest";
import { ErrorServicioNoDisponible } from "../../domain/errors.js";
import { encolarCargaMasivaMascotas } from "./enqueue-bulk-pet-upload.js";

const lote = { mascotas: [{ nombre: "A", especie: "perro" }, { nombre: "B", especie: "gato" }] };

describe("encolarCargaMasivaMascotas", () => {
    it("encola el lote con un identificador de trabajo y dice cuántas quedaron encoladas", async () => {
        const encolados = [];
        const ports = { cola: { enqueue: async (tema, payload) => void encolados.push({ tema, payload }) } };
        expect(await encolarCargaMasivaMascotas(ports, "dueno-1", lote)).toEqual({ encolados: 2 });
        expect(encolados[0].tema).toBe("bulk-pet-upload");
        expect(encolados[0].payload).toMatchObject({ idDueno: "dueno-1", mascotas: lote.mascotas });
        expect(encolados[0].payload.idTrabajo).toMatch(/^[0-9a-f-]{36}$/);
    });

    it("apagada, responde 503 y no encola nada", async () => {
        let llamadas = 0;
        const ports = { cola: { enqueue: () => void llamadas++ } };
        await expect(encolarCargaMasivaMascotas(ports, "d", lote, { disponible: false })).rejects.toBeInstanceOf(ErrorServicioNoDisponible);
        expect(llamadas).toBe(0);
    });

    it("si la cola no acepta el mensaje, no responde que quedó encolado", async () => {
        const ports = { cola: { enqueue: async () => { throw new Error("SQS no responde"); } } };
        await expect(encolarCargaMasivaMascotas(ports, "d", lote)).rejects.toThrow("SQS no responde");
    });
});
