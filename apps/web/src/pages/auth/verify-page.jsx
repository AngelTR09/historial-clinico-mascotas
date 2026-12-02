import { useMutation } from "@tanstack/react-query";
import { MailCheck } from "lucide-react";
import { useState } from "react";
import { Link, Navigate, useLocation, useNavigate } from "react-router-dom";
import { PlantillaAutenticacion } from "../../components/ui/auth-layout";
import { proveedorSesion, SESION_POR_ROL } from "../../lib/sesion";
import { claseBoton } from "../../components/ui/boton";
/**
 * Segundo paso del registro (RNF 03): la cuenta nace inactiva y se activa con el código de 6 dígitos
 * que llegó al correo. Con la sesión local, el código vale 15 minutos, admite 5 intentos y es de un solo uso;
 * con Cognito lo envía y lo comprueba Cognito.
 */
export function PaginaVerificacionCorreo() {
    const { state } = useLocation();
    const navigate = useNavigate();
    const [codigo, setCodigo] = useState("");
    const verificar = useMutation({
        mutationFn: async () => (await proveedorSesion()).verificar({ ...state, codigo }),
        onSuccess: ({ token, rol }) => {
            // Correo confirmado, pero sin la contraseña a mano: se entra desde el inicio de sesión.
            if (!token) {
                navigate("/login", { state: { rol, correo: state.correo } });
                return;
            }
            SESION_POR_ROL[rol].guardar(token);
            navigate(rol === "veterinario" ? "/vet/dashboard" : "/dashboard");
        },
        onError: (error) => {
            if (error.name === "ErrorPerfilPendiente") {
                navigate(error.rol === "veterinario" ? "/vet" : "/register", { state: { completar: true, correo: state.correo, contrasena: state.contrasena, motivo: error.motivo } });
            }
        },
    });
    const reenviar = useMutation({ mutationFn: async () => (await proveedorSesion()).reenviarCodigo({ rol: state.rol, correo: state.correo }) });
    if (!state?.rol || !state?.correo) {
        return <Navigate to="/login" replace/>;
    }
    return (<PlantillaAutenticacion icono={MailCheck} titulo="Verifica tu correo" subtitulo={`Te enviamos un código de 6 dígitos a ${state.correo}.`} pie={<Link to="/login" state={{ rol: state.rol, correo: state.correo }} className="text-sm text-ink-soft hover:text-ink">
          Volver a iniciar sesión
        </Link>}>
      <form className="space-y-4" onSubmit={(evento) => {
            evento.preventDefault();
            verificar.mutate();
        }}>
        <div>
          <label htmlFor="codigo" className="mb-2 block text-sm font-medium text-ink">Código</label>
          <input id="codigo" inputMode="numeric" autoComplete="one-time-code" maxLength={6} value={codigo} onChange={(evento) => setCodigo(evento.target.value.replace(/\D/g, ""))} className="w-full min-h-12 rounded-md border border-control-border px-3 text-center font-mono text-xl tracking-[0.4em] bg-surface text-ink hover:border-ink-soft focus:border-pine focus:outline-none focus:shadow-focus"/>
        </div>

        {verificar.isError && verificar.error.name !== "ErrorPerfilPendiente" && <p role="alert" className="text-sm text-clay-ink">{verificar.error.message}</p>}

        <button type="submit" disabled={codigo.length !== 6 || verificar.isPending} className={claseBoton({ tamano: "lg", bloque: true })}>
          {verificar.isPending ? "Verificando..." : "Verificar"}
        </button>

        <button type="button" onClick={() => reenviar.mutate()} disabled={reenviar.isPending} className="min-h-11 w-full text-sm text-pine underline disabled:opacity-50">
          Reenviar el código
        </button>
        {reenviar.isSuccess && <p role="status" className="text-sm text-ink-soft">Si tu cuenta sigue sin verificar, te enviamos otro código.</p>}
      </form>
    </PlantillaAutenticacion>);
}
