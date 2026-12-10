import { zodResolver } from "@hookform/resolvers/zod";
import { useMutation } from "@tanstack/react-query";
import { esquemaInicioSesion } from "@hcm/shared";
import { LogIn } from "lucide-react";
import { useForm } from "react-hook-form";
import { Link, useLocation, useNavigate } from "react-router-dom";
import { ErrorApi } from "../../api/client";
import { PlantillaAutenticacion } from "../../components/ui/auth-layout";
import { CampoContrasenaVisible } from "../../components/auth/password-input";
import { proveedorSesion, SESION_POR_ROL } from "../../lib/sesion";
import { claseBoton } from "../../components/ui/boton";
const CLASE_INPUT = "w-full min-h-11 rounded-md border border-control-border px-3 bg-surface text-ink hover:border-ink-soft focus:border-pine focus:outline-none focus:shadow-focus";
/**
 * Inicio de sesión con correo y contraseña (RNF 03 y 06). Si la cuenta aún no verificó su correo, el
 * servidor responde 403 y se ofrece pasar a la pantalla del código. En un entorno con Cognito la sesión se abre
 * allí (`lib/sesion`), y quien todavía no tiene cuenta en la aplicación pasa a completar sus datos.
 */
export function PaginaInicioSesion() {
    const navigate = useNavigate();
    const { state } = useLocation();
    const { register, handleSubmit, getValues, formState: { errors }, } = useForm({
        resolver: zodResolver(esquemaInicioSesion),
        defaultValues: { correo: state?.correo ?? "", contrasena: "" },
    });
    const iniciar = useMutation({
        mutationFn: async (valores) => (await proveedorSesion()).iniciarSesion(valores, { rol: state?.rol }),
        onSuccess: ({ token, rol }) => {
            const destino = rol === "veterinario" ? "veterinario" : "dueno";
            SESION_POR_ROL[destino].guardar(token);
            navigate(destino === "veterinario" ? "/vet/dashboard" : "/dashboard");
        },
        onError: (error, valores) => {
            if (error.name === "ErrorPerfilPendiente") {
                navigate(error.rol === "veterinario" ? "/vet" : "/register", { state: { completar: true, correo: valores.correo, contrasena: valores.contrasena } });
            }
        },
    });
    const sinVerificar = iniciar.error instanceof ErrorApi && iniciar.error.status === 403 && /verificar/i.test(iniciar.error.message);
    const datosSinVerificar = sinVerificar ? iniciar.error.datos : null;
    return (<PlantillaAutenticacion icono={LogIn} titulo="Iniciar sesión" subtitulo="Entra con el correo y la contraseña de tu cuenta." pie={<div className="flex flex-col items-center gap-1">
          <Link to="/register" className="text-sm text-ink-soft hover:text-ink">¿No tienes cuenta? Regístrate</Link>
          <Link to="/vet" className="text-sm text-ink-soft hover:text-ink">Soy veterinario: crear cuenta profesional</Link>
        </div>}>
      <form className="space-y-4" noValidate onSubmit={handleSubmit((valores) => iniciar.mutate(valores))}>
        <div>
          <label htmlFor="correo" className="mb-2 block text-sm font-medium text-ink">Correo</label>
          <input id="correo" type="email" inputMode="email" autoComplete="username" autoCapitalize="none" spellCheck={false} maxLength={254} className={CLASE_INPUT} {...register("correo")}/>
          {errors.correo && <p className="mt-2 text-sm font-medium text-clay-ink">{errors.correo.message}</p>}
        </div>
        <div>
          <label htmlFor="contrasena" className="mb-2 block text-sm font-medium text-ink">Contraseña</label>
          <CampoContrasenaVisible id="contrasena" autoComplete="current-password" maxLength={128} {...register("contrasena")}/>
          {errors.contrasena && <p className="mt-2 text-sm font-medium text-clay-ink">{errors.contrasena.message}</p>}
          <Link to="/recuperar" className="mt-2 inline-block text-sm text-pine underline">¿Olvidaste tu contraseña?</Link>
        </div>

        {iniciar.isError && iniciar.error.name !== "ErrorPerfilPendiente" && <p role="alert" className="text-sm text-clay-ink">{iniciar.error.message}</p>}
        {sinVerificar && (<button type="button" onClick={() => navigate("/verificar", { state: { rol: datosSinVerificar?.rol ?? "dueno", correo: getValues("correo"), ...datosSinVerificar?.estado } })} className="min-h-11 text-sm text-pine underline">
            Ingresar el código de verificación
          </button>)}

        <button type="submit" disabled={iniciar.isPending} className={claseBoton({ tamano: "lg", bloque: true })}>
          {iniciar.isPending ? "Entrando..." : "Entrar"}
        </button>
      </form>
    </PlantillaAutenticacion>);
}
