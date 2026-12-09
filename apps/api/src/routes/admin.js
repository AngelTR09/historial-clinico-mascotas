import { esquemaCambioEstadoVeterinario, esquemaCambioSuspension, esquemaFiltroVeterinariosAdmin, esquemaIdAdmin } from "@hcm/shared";
import { registrarAuditoria } from "../audit/record-audit.js";
import { fabricaExigirAdministrador } from "../plugins/auth.js";
import { cambiarSuspensionDueno, listarDuenosAdmin } from "../use-cases/admin/duenos.js";
import { cambiarEstadoVeterinario, listarVeterinariosAdmin } from "../use-cases/admin/veterinarios.js";

/**
 * Panel de administración. Todo exige una cuenta de dueño marcada como administrador (`owners.is_admin`);
 * cualquier otra recibe 403. Cada cambio queda en el registro de auditoría.
 */
export async function rutasAdministracion(app, opts) {
    const exigirAdministrador = fabricaExigirAdministrador(opts.ports);
    const auditar = (request, accion) => registrarAuditoria({ tipoActor: "dueno", idActor: request.idDueno, idMascota: null, accion, ip: request.ip });

    // La web lo consulta para saber si muestra el enlace al panel.
    app.get("/admin/yo", { preHandler: exigirAdministrador }, async () => ({ administrador: true }));

    app.get("/admin/veterinarios", { preHandler: exigirAdministrador }, async (request) => {
        const { estado } = esquemaFiltroVeterinariosAdmin.parse(request.query);
        return listarVeterinariosAdmin(estado);
    });

    app.post("/admin/veterinarios/:id/estado", { preHandler: exigirAdministrador }, async (request) => {
        const { id } = esquemaIdAdmin.parse(request.params);
        const { estado } = esquemaCambioEstadoVeterinario.parse(request.body);
        const veterinario = await cambiarEstadoVeterinario(id, estado);
        await auditar(request, estado === "aprobado" ? "admin_aprobar_veterinario" : "admin_rechazar_veterinario");
        return veterinario;
    });

    app.get("/admin/duenos", { preHandler: exigirAdministrador }, async () => listarDuenosAdmin());

    app.post("/admin/duenos/:id/suspension", { preHandler: exigirAdministrador }, async (request) => {
        const { id } = esquemaIdAdmin.parse(request.params);
        const { suspendido } = esquemaCambioSuspension.parse(request.body);
        const resultado = await cambiarSuspensionDueno(request.idDueno, id, suspendido);
        await auditar(request, suspendido ? "admin_suspender_dueno" : "admin_reactivar_dueno");
        return resultado;
    });
}
