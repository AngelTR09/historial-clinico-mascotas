import { zodResolver } from "@hookform/resolvers/zod";
import { useMutation } from "@tanstack/react-query";
import { esquemaContrasena, esquemaOlvidoContrasena } from "@hcm/shared";
import { KeyRound } from "lucide-react";
import { useState } from "react";
import { useForm } from "react-hook-form";
import { Link } from "react-router-dom";
import { z } from "zod";
import { CampoContrasenaVisible } from "../../components/auth/password-input";
import { PlantillaAutenticacion } from "../../components/ui/auth-layout";
import { claseBoton } from "../../components/ui/boton";
import { proveedorSesion } from "../../lib/sesion";

const CLASE_INPUT = "w-full min-h-11 rounded-md border border-control-border px-3 bg-surface text-ink hover:border-ink-soft focus:border-pine focus:outline-none focus:shadow-focus";

const esquemaNueva = z
    .object({
        codigo: z.string().regex(/^\d{6}$/, "El código tiene 6 dígitos"),
        contrasenaNueva: esquemaContrasena,
        confirmarContrasena: z.string(),
    })
    .refine((v) => v.contrasenaNueva === v.confirmarContrasena, { path: ["confirmarContrasena"], message: "Las contraseñas no coinciden" });

function Mensaje({ error }) {
    return error ? <p className="mt-2 text-sm font-medium text-clay-ink">{error.message}</p> : null;
}

function PedirCodigo({ alEnviar }) {
    const { register, handleSubmit, formState: { errors } } = useForm({
        resolver: zodResolver(esquemaOlvidoContrasena),
        defaultValues: { correo: "" },
    });
    const pedir = useMutation({
        mutationFn: async ({ correo }) => (await proveedorSesion()).olvideContrasena({ correo }),
        onSuccess: (_respuesta, { correo }) => alEnviar(correo),
    });
    return (<form className="space-y-4" noValidate onSubmit={handleSubmit((valores) => pedir.mutate(valores))}>
      <div>
        <label htmlFor="correo" className="mb-2 block text-sm font-medium text-ink">Correo</label>
        <input id="correo" type="email" inputMode="email" autoComplete="username" autoCapitalize="none" spellCheck={false} maxLength={254} className={CLASE_INPUT} {...register("correo")}/>
        <Mensaje error={errors.correo}/>
      </div>
      {pedir.isError && <p role="alert" className="text-sm text-clay-ink">{pedir.error.message}</p>}
      <button type="submit" disabled={pedir.isPending} className={claseBoton({ tamano: "lg", bloque: true })}>
        {pedir.isPending ? "Enviando..." : "Enviarme el código"}
      </button>
    </form>);
}

function ElegirContrasena({ correo, alTerminar }) {
    const { register, handleSubmit, formState: { errors } } = useForm({
        resolver: zodResolver(esquemaNueva),
        defaultValues: { codigo: "", contrasenaNueva: "", confirmarContrasena: "" },
    });
    const guardar = useMutation({
        mutationFn: async ({ codigo, contrasenaNueva }) => (await proveedorSesion()).restablecerContrasena({ correo, codigo, contrasenaNueva }),
        onSuccess: alTerminar,
    });
    const reenviar = useMutation({
        mutationFn: async () => (await proveedorSesion()).olvideContrasena({ correo }),
    });
    return (<form className="space-y-4" noValidate onSubmit={handleSubmit((valores) => guardar.mutate(valores))}>
      <p role="status" className="text-sm text-ink-soft">
        Si hay una cuenta con {correo}, te enviamos un código de 6 dígitos. Revisa también la carpeta de spam.
      </p>
      <div>
        <label htmlFor="codigo" className="mb-2 block text-sm font-medium text-ink">Código</label>
        <input id="codigo" inputMode="numeric" autoComplete="one-time-code" maxLength={6} className={CLASE_INPUT} {...register("codigo")}/>
        <Mensaje error={errors.codigo}/>
      </div>
      <div>
        <label htmlFor="contrasenaNueva" className="mb-2 block text-sm font-medium text-ink">Contraseña nueva</label>
        <CampoContrasenaVisible id="contrasenaNueva" autoComplete="new-password" maxLength={128} {...register("contrasenaNueva")}/>
        <p className="mt-1 text-xs text-ink-faint">Al menos 12 caracteres, con minúscula, mayúscula, número y símbolo.</p>
        <Mensaje error={errors.contrasenaNueva}/>
      </div>
      <div>
        <label htmlFor="confirmarContrasena" className="mb-2 block text-sm font-medium text-ink">Repite la contraseña nueva</label>
        <CampoContrasenaVisible id="confirmarContrasena" autoComplete="new-password" maxLength={128} {...register("confirmarContrasena")}/>
        <Mensaje error={errors.confirmarContrasena}/>
      </div>
      {guardar.isError && <p role="alert" className="text-sm text-clay-ink">{guardar.error.message}</p>}
      <button type="submit" disabled={guardar.isPending} className={claseBoton({ tamano: "lg", bloque: true })}>
        {guardar.isPending ? "Guardando..." : "Guardar contraseña"}
      </button>
      <button type="button" disabled={reenviar.isPending} onClick={() => reenviar.mutate()} className="min-h-11 text-sm text-pine underline">
        Reenviar el código
      </button>
      {reenviar.isSuccess && <p role="status" className="text-sm text-ink-soft">Listo. Entre un código y otro hay que esperar un minuto.</p>}
      {reenviar.isError && <p role="alert" className="text-sm text-clay-ink">{reenviar.error.message}</p>}
    </form>);
}

/** "Olvidé mi contraseña": se pide el correo y, con el código que llega, se elige una contraseña nueva. */
export function PaginaOlvideContrasena() {
    const [correo, setCorreo] = useState(null);
    const [terminado, setTerminado] = useState(false);
    let contenido = <PedirCodigo alEnviar={setCorreo}/>;
    if (terminado) {
        contenido = (<div className="space-y-4">
          <p role="status" className="text-sm font-medium text-pine-ink">Listo, tu contraseña se cambió.</p>
          <Link to="/login" state={{ correo }} className={claseBoton({ tamano: "lg", bloque: true })}>Iniciar sesión</Link>
        </div>);
    }
    else if (correo) {
        contenido = <ElegirContrasena correo={correo} alTerminar={() => setTerminado(true)}/>;
    }
    return (<PlantillaAutenticacion icono={KeyRound} titulo="Recuperar contraseña" subtitulo="Te enviamos un código al correo para que elijas una nueva." pie={<Link to="/login" className="text-sm text-ink-soft hover:text-ink">Volver a iniciar sesión</Link>}>
      {contenido}
    </PlantillaAutenticacion>);
}
