import { zodResolver } from "@hookform/resolvers/zod";
import { useMutation } from "@tanstack/react-query";
import { esquemaContrasena } from "@hcm/shared";
import { KeyRound } from "lucide-react";
import { useForm } from "react-hook-form";
import { Link } from "react-router-dom";
import { z } from "zod";
import { CampoContrasenaVisible } from "../../components/auth/password-input";
import { PlantillaAutenticacion } from "../../components/ui/auth-layout";
import { claseBoton } from "../../components/ui/boton";
import { proveedorSesion } from "../../lib/sesion";

const esquema = z
    .object({
        contrasenaActual: z.string().min(1, "Escribe tu contraseña actual").max(128),
        contrasenaNueva: esquemaContrasena,
        confirmarContrasena: z.string(),
    })
    .refine((v) => v.contrasenaNueva === v.confirmarContrasena, { path: ["confirmarContrasena"], message: "Las contraseñas no coinciden" })
    .refine((v) => v.contrasenaNueva !== v.contrasenaActual, { path: ["contrasenaNueva"], message: "Elige una contraseña distinta a la actual" });

const CAMPOS = [
    { nombre: "contrasenaActual", etiqueta: "Contraseña actual", autoComplete: "current-password" },
    { nombre: "contrasenaNueva", etiqueta: "Contraseña nueva", autoComplete: "new-password", ayuda: "Al menos 12 caracteres, con minúscula, mayúscula, número y símbolo." },
    { nombre: "confirmarContrasena", etiqueta: "Repite la contraseña nueva", autoComplete: "new-password" },
];

/** Cambio de contraseña con la sesión abierta, para dueños (y administradores) y para veterinarios. */
export function PaginaCambiarContrasena({ rol = "dueno" }) {
    const panel = rol === "veterinario" ? "/vet/dashboard" : "/dashboard";
    const { register, handleSubmit, reset, formState: { errors } } = useForm({
        resolver: zodResolver(esquema),
        defaultValues: { contrasenaActual: "", contrasenaNueva: "", confirmarContrasena: "" },
    });
    const cambiar = useMutation({
        mutationFn: async ({ contrasenaActual, contrasenaNueva }) => (await proveedorSesion()).cambiarContrasena({ rol, contrasenaActual, contrasenaNueva }),
        onSuccess: () => reset(),
    });
    return (<PlantillaAutenticacion icono={KeyRound} titulo="Cambiar contraseña" subtitulo="Escribe la actual y elige una nueva." pie={<Link to={panel} className="text-sm text-ink-soft hover:text-ink">Volver a mi panel</Link>}>
      <form className="space-y-4" noValidate onSubmit={handleSubmit((valores) => cambiar.mutate(valores))}>
        {CAMPOS.map(({ nombre, etiqueta, autoComplete, ayuda }) => (<div key={nombre}>
            <label htmlFor={nombre} className="mb-2 block text-sm font-medium text-ink">{etiqueta}</label>
            <CampoContrasenaVisible id={nombre} autoComplete={autoComplete} maxLength={128} {...register(nombre)}/>
            {ayuda && <p className="mt-1 text-xs text-ink-faint">{ayuda}</p>}
            {errors[nombre] && <p className="mt-2 text-sm font-medium text-clay-ink">{errors[nombre].message}</p>}
          </div>))}
        {cambiar.isError && <p role="alert" className="text-sm text-clay-ink">{cambiar.error.message}</p>}
        {cambiar.isSuccess && <p role="status" className="text-sm font-medium text-pine-ink">Listo, tu contraseña se cambió.</p>}
        <button type="submit" disabled={cambiar.isPending} className={claseBoton({ bloque: true })}>
          {cambiar.isPending ? "Cambiando..." : "Cambiar contraseña"}
        </button>
      </form>
    </PlantillaAutenticacion>);
}
