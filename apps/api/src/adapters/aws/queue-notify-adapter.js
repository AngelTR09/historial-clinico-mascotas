import { TEMA_CORREO } from "../../domain/temas-cola.js";
import { renderizarCorreo } from "../../domain/plantillas-correo.js";

/**
 * Implementación de `NotifyPort` que no envía el correo: lo encola para el notificador, la Lambda que
 * corre fuera de la VPC y sí llega a SES. Sirve para un proceso en subred privada sin NAT.
 *
 * La promesa se resuelve cuando SQS aceptó el mensaje, no cuando el correo salió; si SES falla, SQS
 * reintenta y al agotar los intentos el mensaje queda en la DLQ, que tiene alarma. Una plantilla
 * desconocida falla aquí, antes de encolar un mensaje que nunca se podría entregar.
 */
export class AdaptadorNotificacionCola {
    cola;
    constructor({ cola }) {
        if (!cola) {
            throw new Error("AdaptadorNotificacionCola necesita el adaptador de cola");
        }
        this.cola = cola;
    }
    async notify(input) {
        renderizarCorreo(input.template, input.data);
        await this.cola.enqueue(TEMA_CORREO, { to: input.to, template: input.template, data: input.data });
    }
}
