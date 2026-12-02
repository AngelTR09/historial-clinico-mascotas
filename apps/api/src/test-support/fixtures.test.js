import "../env.js";
import { eq } from "drizzle-orm";
import { describe, expect, it } from "vitest";
import { db } from "../db/client.js";
import { mascotas, recordatoriosDespachados } from "../db/schema.js";
import { crearDuenoYMascotaAislados, crearRastreadorFixtures, limpiarFixtures } from "./fixtures.js";

describe("limpieza de datos de prueba", () => {
    it("no falla si otro proceso está anotando un recordatorio de la mascota en ese momento", async () => {
        const rastreador = crearRastreadorFixtures();
        const { idMascota } = await crearDuenoYMascotaAislados(rastreador);
        let avisarInsertado;
        const insertado = new Promise((listo) => (avisarInsertado = listo));
        let soltar;
        const retenido = new Promise((listo) => (soltar = listo));
        // Como el barrido de recordatorios de otro archivo: inserta y todavía no confirma.
        const barrido = db.transaction(async (tx) => {
            await tx.insert(recordatoriosDespachados).values({ idMascota, concepto: "desparasitacion", venceEn: "2026-12-01", etapa: "por_vencer" });
            avisarInsertado();
            await retenido;
        });
        await insertado;
        const limpieza = limpiarFixtures(rastreador);
        setTimeout(soltar, 150);

        await expect(limpieza).resolves.toBeUndefined();
        await barrido;
        expect(await db.select().from(mascotas).where(eq(mascotas.id, idMascota))).toEqual([]);
    });
});
