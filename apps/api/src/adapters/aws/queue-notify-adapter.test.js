import { describe, expect, it } from "vitest";
import { TEMA_CORREO } from "../../domain/temas-cola.js";
import { AdaptadorNotificacionCola } from "./queue-notify-adapter.js";

const correo = { to: "dueno@example.com", template: "codigo_verificacion", data: { codigo: "654321", minutosVigencia: 15 } };

describe("AdaptadorNotificacionCola (NotifyPort a través de SQS)", () => {
    it("encola el correo completo para que lo entregue el notificador", async () => {
        const encolados = [];
        const adaptador = new AdaptadorNotificacionCola({ cola: { enqueue: async (tema, payload) => void encolados.push({ tema, payload }) } });
        await adaptador.notify(correo);
        expect(encolados).toEqual([{ tema: TEMA_CORREO, payload: correo }]);
    });

    it("propaga el fallo de la cola: quien envía sabe que el correo no quedó guardado", async () => {
        const adaptador = new AdaptadorNotificacionCola({ cola: { enqueue: async () => { throw new Error("SQS no responde"); } } });
        await expect(adaptador.notify(correo)).rejects.toThrow("SQS no responde");
    });

    it("una plantilla desconocida no llega a la cola", async () => {
        let llamadas = 0;
        const adaptador = new AdaptadorNotificacionCola({ cola: { enqueue: async () => void llamadas++ } });
        await expect(adaptador.notify({ ...correo, template: "no_existe" })).rejects.toThrow();
        expect(llamadas).toBe(0);
    });

    it("sin cola no arranca", () => {
        expect(() => new AdaptadorNotificacionCola({})).toThrow(/cola/);
    });
});
