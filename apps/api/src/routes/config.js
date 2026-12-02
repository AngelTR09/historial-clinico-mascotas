/**
 * Configuración pública que la web pide al arrancar una sesión. La web se compila una sola vez y se promueve de
 * `dev` a `prod`, así que no puede llevar dentro el user pool de un entorno: se lo pregunta a su API.
 * Solo salen identificadores públicos (los mismos que van dentro de cualquier aplicación web que use Cognito).
 */
export async function rutasConfiguracion(app, opts) {
    app.get("/config", async (_request, reply) => {
        reply.header("Cache-Control", "no-store");
        return { autenticacion: opts.ports.autenticacion.configuracionWeb?.() ?? { proveedor: "local" } };
    });
}
