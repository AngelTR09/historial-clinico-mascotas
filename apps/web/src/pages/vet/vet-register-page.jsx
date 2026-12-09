import { zodResolver } from "@hookform/resolvers/zod";
import { useMutation } from "@tanstack/react-query";
import { esquemaCreacionVeterinario } from "@hcm/shared";
import { z } from "zod";
import { Stethoscope } from "lucide-react";
import { useForm } from "react-hook-form";
import { Link, useLocation, useNavigate } from "react-router-dom";
import { proveedorSesion, SESION_POR_ROL } from "../../lib/sesion";
import { PlantillaAutenticacion } from "../../components/ui/auth-layout";
import { CamposContrasena } from "../../components/auth/password-fields";
import { claseBoton } from "../../components/ui/boton";
import { entrada } from "../../lib/entrada";
import { Entrada } from "../../components/ui/campo";
const esquemaFormulario = esquemaCreacionVeterinario.and(z.object({ confirmarContrasena: z.string() })).refine((datos) => datos.contrasena === datos.confirmarContrasena, { message: "Las contraseñas no coinciden", path: ["confirmarContrasena"] });
// Códigos ISO 3166-1 alfa-2; el nombre se resuelve con Intl para no mantener una tabla de traducciones.
const CODIGOS_PAIS = ["PE", "AR", "BO", "BR", "CL", "CO", "CR", "CU", "DO", "EC", "SV", "ES", "US", "GT", "HN", "MX", "NI", "PA", "PY", "PT", "UY", "VE", "CA", "FR", "DE", "IT", "GB"];
const nombresPais = new Intl.DisplayNames(["es"], { type: "region" });
const OPCIONES_PAIS = CODIGOS_PAIS.map((codigo) => ({ codigo, nombre: nombresPais.of(codigo) })).sort((a, b) => a.nombre.localeCompare(b.nombre, "es"));
const CLASE_INPUT = "w-full min-h-11 rounded-md border border-control-border px-3 bg-surface text-ink hover:border-ink-soft focus:border-pine focus:outline-none focus:shadow-focus";
export function PaginaRegistroVeterinario() {
    const navigate = useNavigate();
    const { state } = useLocation();
    // Con Cognito: la persona ya tiene usuario y contraseña, y solo faltan sus datos profesionales.
    const completar = state?.completar ? state : null;
    const { register, handleSubmit, formState: { errors }, } = useForm({
        resolver: zodResolver(esquemaFormulario),
        defaultValues: {
            pais: "PE",
            ...(completar ? { correo: completar.correo, contrasena: completar.contrasena, confirmarContrasena: completar.contrasena } : {}),
        },
    });
    const mutation = useMutation({
        mutationFn: async ({ confirmarContrasena: _confirmacion, ...input }) => {
            const proveedor = await proveedorSesion();
            if (completar) {
                const { correo, contrasena, ...datos } = input;
                return { sesion: await proveedor.completar({ rol: "veterinario", datos, correo, contrasena }) };
            }
            return { estado: await proveedor.registrar("veterinario", input) };
        },
        onSuccess: ({ sesion, estado }, valores) => {
            if (sesion) {
                SESION_POR_ROL[sesion.rol].guardar(sesion.token);
                navigate(sesion.rol === "veterinario" ? "/vet/dashboard" : "/dashboard");
                return;
            }
            // La cuenta nace inactiva y pendiente de aprobación: primero se verifica el correo.
            navigate("/verificar", { state: { rol: "veterinario", correo: valores.correo.trim().toLowerCase(), ...estado } });
        },
    });
    return (<PlantillaAutenticacion imagen="/img/veterinario-portada.webp" altImagen="Veterinaria sonriendo con una tableta en su consultorio" icono={Stethoscope} titulo="Cuenta de veterinario" subtitulo="Registra tu licencia profesional. Tu cuenta queda en revisión hasta que el equipo de Historial Clínico Mascotas la apruebe." pie={<div className="flex flex-col items-center gap-1">
          <Link to="/login" state={{ rol: "veterinario" }} className="text-sm text-ink-soft hover:text-ink">¿Ya tienes cuenta? Inicia sesión</Link>
          <Link to={completar ? "/register" : "/"} state={completar} className="text-sm text-ink-soft hover:text-ink">Soy dueño de una mascota</Link>
        </div>}>
      <form className="space-y-4" onSubmit={handleSubmit((values) => mutation.mutate(values))}>
        {completar && (<p role="status" className="text-sm text-ink-soft">
            {completar.motivo ?? "Tu correo ya está confirmado. Completa tus datos profesionales para terminar el registro."}
          </p>)}
        <div>
          <label htmlFor="vet-pais" className="mb-2 block text-sm font-medium text-ink">País de tu licencia</label>
          <select id="vet-pais" className={CLASE_INPUT} {...register("pais")}>
            {OPCIONES_PAIS.map(({ codigo, nombre }) => (<option key={codigo} value={codigo}>
                {nombre}
              </option>))}
          </select>
          {errors.pais && <p className="mt-2 text-sm font-medium text-clay-ink">{errors.pais.message}</p>}
        </div>

        <div>
          <label htmlFor="vet-autoridad" className="mb-2 block text-sm font-medium text-ink">Entidad que emitió tu licencia</label>
          <Entrada id="vet-autoridad" className={CLASE_INPUT} placeholder="Ej.: CMVP, Colegio Oficial de Veterinarios de Madrid" {...register("autoridadEmisora")} {...entrada("autoridad")}/>
          {errors.autoridadEmisora && <p className="mt-2 text-sm font-medium text-clay-ink">{errors.autoridadEmisora.message}</p>}
        </div>

        <div>
          <label htmlFor="vet-licencia" className="mb-2 block text-sm font-medium text-ink">Número de licencia o colegiatura</label>
          <Entrada id="vet-licencia" className={`${CLASE_INPUT} font-mono`} {...register("numeroLicencia")} {...entrada("licencia")}/>
          {errors.numeroLicencia && <p className="mt-2 text-sm font-medium text-clay-ink">{errors.numeroLicencia.message}</p>}
        </div>

        <div>
          <label htmlFor="vet-fiscal" className="mb-2 block text-sm font-medium text-ink">
            Identificador fiscal del establecimiento <span className="font-normal text-ink-soft">(opcional)</span>
          </label>
          <Entrada id="vet-fiscal" className={`${CLASE_INPUT} font-mono`} placeholder="RUC, EIN, NIF..." {...register("identificadorFiscal")} {...entrada("fiscal")}/>
          {errors.identificadorFiscal && <p className="mt-2 text-sm font-medium text-clay-ink">{errors.identificadorFiscal.message}</p>}
        </div>

        <div>
          <label htmlFor="correo" className="mb-2 block text-sm font-medium text-ink">Correo</label>
          <Entrada id="correo" type="email" autoComplete="username" readOnly={Boolean(completar)} className={CLASE_INPUT} {...register("correo")} {...entrada("correo")}/>
          {errors.correo && <p className="mt-2 text-sm font-medium text-clay-ink">{errors.correo.message}</p>}
        </div>

        {!completar && <CamposContrasena register={register} errors={errors}/>}

        {mutation.isError && <p className="text-sm text-clay-ink">{mutation.error.message}</p>}

        <button type="submit" disabled={mutation.isPending} className={claseBoton({ tamano: "lg", bloque: true })}>
          {mutation.isPending ? "Enviando..." : "Solicitar cuenta profesional"}
        </button>
      </form>
    </PlantillaAutenticacion>);
}
