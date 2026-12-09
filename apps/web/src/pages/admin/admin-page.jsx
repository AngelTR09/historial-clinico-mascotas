import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { ArrowLeft, Ban, Check, ShieldCheck, ShieldOff, Undo2, X } from "lucide-react";
import { useState } from "react";
import { Link } from "react-router-dom";
import { api, ErrorApi } from "../../api/client";
import { Aviso } from "../../components/ui/aviso";
import { claseBoton } from "../../components/ui/boton";
import { EncabezadoSeccion } from "../../components/ui/encabezado-seccion";
import { AvisoError } from "../../components/ui/error-banner";
import { EsqueletoLista } from "../../components/ui/list-skeleton";
import { EncabezadoPagina } from "../../components/ui/page-header";

const FILTROS = [
    { valor: "", etiqueta: "Todos" },
    { valor: "pendiente", etiqueta: "Pendientes" },
    { valor: "aprobado", etiqueta: "Aprobados" },
    { valor: "rechazado", etiqueta: "Rechazados" },
];
const ETIQUETA_ESTADO = { pendiente: "Pendiente", aprobado: "Aprobado", rechazado: "Rechazado" };
const CLASE_ESTADO = {
    pendiente: "border-gold bg-gold-tint text-gold-ink",
    aprobado: "border-pine bg-pine-tint text-pine-ink",
    rechazado: "border-clay bg-clay-tint text-clay-ink",
};

function Insignia({ clase, children }) {
    return <span className={`inline-flex items-center rounded-full border px-2 py-0.5 text-xs font-medium ${clase}`}>{children}</span>;
}

function FilaVeterinario({ veterinario, ocupado, alCambiar }) {
    const { id, estado, razonSocial, autoridadEmisora, pais, numeroLicencia, identificadorFiscal, correo } = veterinario;
    const etiqueta = razonSocial ?? correo ?? numeroLicencia;
    const cambiar = (nuevo, pregunta) => {
        if (!pregunta || window.confirm(pregunta)) alCambiar(id, nuevo);
    };
    return (<li className="flex flex-col gap-3 rounded-lg border border-border bg-surface p-4 shadow-xs sm:flex-row sm:items-center sm:justify-between">
      <div className="min-w-0">
        <p className="flex flex-wrap items-center gap-2 font-medium text-ink">
          <span className="break-words">{etiqueta}</span>
          <Insignia clase={CLASE_ESTADO[estado]}>{ETIQUETA_ESTADO[estado]}</Insignia>
        </p>
        <p className="mt-1 break-words text-sm text-ink-soft">
          {autoridadEmisora} · {pais} · licencia <span className="font-mono">{numeroLicencia}</span>
          {identificadorFiscal && <> · RUC/ID <span className="font-mono">{identificadorFiscal}</span></>}
        </p>
        {correo && razonSocial && <p className="break-words text-sm text-ink-soft">{correo}</p>}
      </div>
      <div className="flex flex-wrap gap-2">
        {estado !== "aprobado" && (<button type="button" disabled={ocupado} aria-label={`Aprobar a ${etiqueta}`} onClick={() => cambiar("aprobado")} className={claseBoton({ tamano: "sm" })}>
            <Check className="h-4 w-4" aria-hidden="true"/> {estado === "rechazado" ? "Aprobar de nuevo" : "Aprobar"}
          </button>)}
        {estado === "pendiente" && (<button type="button" disabled={ocupado} aria-label={`Rechazar a ${etiqueta}`} onClick={() => cambiar("rechazado", `¿Rechazar la solicitud de ${etiqueta}?`)} className={claseBoton({ variante: "secundaria", tamano: "sm" })}>
            <X className="h-4 w-4" aria-hidden="true"/> Rechazar
          </button>)}
        {estado === "aprobado" && (<button type="button" disabled={ocupado} aria-label={`Revocar a ${etiqueta}`} onClick={() => cambiar("rechazado", `¿Revocar a ${etiqueta}? Dejará de poder abrir expedientes y registrar eventos.`)} className={claseBoton({ variante: "peligro", tamano: "sm" })}>
            <Ban className="h-4 w-4" aria-hidden="true"/> Revocar
          </button>)}
      </div>
    </li>);
}

function SeccionVeterinarios() {
    const queryClient = useQueryClient();
    const [filtro, setFiltro] = useState("");
    const consulta = useQuery({ queryKey: ["admin", "veterinarios"], queryFn: () => api.get("/admin/veterinarios") });
    // La lista es corta (la API entrega hasta 500): se filtra aquí y el cambio de filtro no espera a la red.
    const visibles = consulta.data?.filter((veterinario) => !filtro || veterinario.estado === filtro);
    const cambiar = useMutation({
        mutationFn: ({ id, estado }) => api.post(`/admin/veterinarios/${id}/estado`, { estado }),
        onSuccess: () => queryClient.invalidateQueries({ queryKey: ["admin", "veterinarios"] }),
    });
    return (<section aria-labelledby="titulo-veterinarios">
      <div className="mb-4 flex flex-wrap items-center justify-between gap-3">
        <h2 id="titulo-veterinarios" className="font-display text-2xl font-semibold text-ink">Veterinarios</h2>
        <label className="flex items-center gap-2 text-sm text-ink-soft">
          Mostrar
          <select value={filtro} onChange={(evento) => setFiltro(evento.target.value)} className="min-h-11 rounded-md border border-control-border bg-surface px-3 text-ink focus:border-pine focus:outline-none focus:shadow-focus">
            {FILTROS.map((opcion) => (<option key={opcion.valor} value={opcion.valor}>{opcion.etiqueta}</option>))}
          </select>
        </label>
      </div>
      {cambiar.isError && <Aviso variante="peligro" className="mb-4"><p>{cambiar.error.message}</p></Aviso>}
      {consulta.isLoading && <EsqueletoLista />}
      {consulta.isError && <AvisoError mensaje="No se pudo cargar la lista de veterinarios." alReintentar={() => consulta.refetch()}/>}
      {visibles?.length === 0 && <p className="text-sm text-ink-soft">No hay veterinarios en esta lista.</p>}
      <ul className="space-y-3">
        {visibles?.map((veterinario) => (<FilaVeterinario key={veterinario.id} veterinario={veterinario} ocupado={cambiar.isPending} alCambiar={(id, estado) => cambiar.mutate({ id, estado })}/>))}
      </ul>
    </section>);
}

function FilaDueno({ dueno, esGeneral, ocupado, alSuspender, alCambiarCargo }) {
    const nombre = `${dueno.nombres} ${dueno.apellidos}`;
    const suspendido = dueno.suspendidoEn !== null;
    // El general no se toca. A otro administrador solo lo gestiona el general; a un dueño común, cualquier administrador.
    const puedeSuspender = !dueno.esAdministradorGeneral && (!dueno.esAdministrador || esGeneral);
    const puedeCambiarCargo = esGeneral && !dueno.esAdministradorGeneral && (dueno.esAdministrador || !suspendido);
    return (<li className="flex flex-col gap-3 rounded-lg border border-border bg-surface p-4 shadow-xs sm:flex-row sm:items-center sm:justify-between">
      <div className="min-w-0">
        <p className="flex flex-wrap items-center gap-2 font-medium text-ink">
          <span className="break-words">{nombre}</span>
          {dueno.esAdministradorGeneral && <Insignia clase="border-gold bg-gold-tint text-gold-ink">Administrador general</Insignia>}
          {dueno.esAdministrador && !dueno.esAdministradorGeneral && <Insignia clase="border-pine bg-pine-tint text-pine-ink">Administrador</Insignia>}
          {suspendido && <Insignia clase="border-clay bg-clay-tint text-clay-ink">Suspendido</Insignia>}
        </p>
        <p className="mt-1 break-words text-sm text-ink-soft">{dueno.correo} · {dueno.mascotas} {dueno.mascotas === 1 ? "mascota" : "mascotas"}</p>
      </div>
      <div className="flex flex-wrap gap-2">
        {puedeCambiarCargo && (dueno.esAdministrador
          ? (<button type="button" disabled={ocupado} aria-label={`Quitar el cargo de administrador a ${nombre}`} onClick={() => window.confirm(`¿Quitar el cargo de administrador a ${nombre}?`) && alCambiarCargo(dueno.id, false)} className={claseBoton({ variante: "secundaria", tamano: "sm" })}>
              <ShieldOff className="h-4 w-4" aria-hidden="true"/> Quitar administrador
            </button>)
          : (<button type="button" disabled={ocupado} aria-label={`Nombrar administrador a ${nombre}`} onClick={() => window.confirm(`¿Nombrar administrador a ${nombre}? Podrá aprobar veterinarios y suspender dueños.`) && alCambiarCargo(dueno.id, true)} className={claseBoton({ variante: "secundaria", tamano: "sm" })}>
              <ShieldCheck className="h-4 w-4" aria-hidden="true"/> Nombrar administrador
            </button>))}
        {puedeSuspender && (suspendido
          ? (<button type="button" disabled={ocupado} aria-label={`Reactivar a ${nombre}`} onClick={() => alSuspender(dueno.id, false)} className={claseBoton({ variante: "secundaria", tamano: "sm" })}>
              <Undo2 className="h-4 w-4" aria-hidden="true"/> Reactivar
            </button>)
          : (<button type="button" disabled={ocupado} aria-label={`Suspender a ${nombre}`} onClick={() => window.confirm(`¿Suspender la cuenta de ${nombre}? No podrá usar la aplicación hasta que la reactives.`) && alSuspender(dueno.id, true)} className={claseBoton({ variante: "peligro", tamano: "sm" })}>
              <Ban className="h-4 w-4" aria-hidden="true"/> Suspender
            </button>))}
      </div>
    </li>);
}

function SeccionDuenos({ esGeneral }) {
    const queryClient = useQueryClient();
    const consulta = useQuery({ queryKey: ["admin", "duenos"], queryFn: () => api.get("/admin/duenos") });
    const alTerminar = () => queryClient.invalidateQueries({ queryKey: ["admin", "duenos"] });
    const suspender = useMutation({ mutationFn: ({ id, suspendido }) => api.post(`/admin/duenos/${id}/suspension`, { suspendido }), onSuccess: alTerminar });
    const cambiarCargo = useMutation({ mutationFn: ({ id, administrador }) => api.post(`/admin/duenos/${id}/administrador`, { administrador }), onSuccess: alTerminar });
    const error = suspender.error ?? cambiarCargo.error;
    return (<section aria-labelledby="titulo-duenos">
      <h2 id="titulo-duenos" className="mb-4 font-display text-2xl font-semibold text-ink">Dueños</h2>
      {error && <Aviso variante="peligro" className="mb-4"><p>{error.message}</p></Aviso>}
      {consulta.isLoading && <EsqueletoLista />}
      {consulta.isError && <AvisoError mensaje="No se pudo cargar la lista de dueños." alReintentar={() => consulta.refetch()}/>}
      <ul className="space-y-3">
        {consulta.data?.map((dueno) => (<FilaDueno key={dueno.id} dueno={dueno} esGeneral={esGeneral} ocupado={suspender.isPending || cambiarCargo.isPending} alSuspender={(id, suspendido) => suspender.mutate({ id, suspendido })} alCambiarCargo={(id, administrador) => cambiarCargo.mutate({ id, administrador })}/>))}
      </ul>
    </section>);
}

const PESTANAS = [
    { id: "veterinarios", etiqueta: "Veterinarios" },
    { id: "duenos", etiqueta: "Dueños" },
];

export function PaginaAdministracion() {
    const [pestana, setPestana] = useState("veterinarios");
    const acceso = useQuery({ queryKey: ["admin", "yo"], queryFn: () => api.get("/admin/yo"), retry: false });
    const sinPermiso = acceso.error instanceof ErrorApi && acceso.error.status === 403;
    const esGeneral = acceso.data?.general === true;
    return (<div className="min-h-screen bg-canvas">
      <EncabezadoPagina mostrarCerrarSesion/>
      <main id="contenido" className="mx-auto max-w-page px-4 py-6 sm:px-6 sm:py-8">
        <Link to="/dashboard" className="mb-4 inline-flex min-h-11 items-center gap-1 text-sm text-ink-soft hover:text-ink">
          <ArrowLeft className="h-4 w-4" aria-hidden="true"/> Mis mascotas
        </Link>
        <EncabezadoSeccion sobretitulo="Administración" titulo="Panel de administración" descripcion={esGeneral ? "Eres el administrador general: además de aprobar veterinarios y suspender dueños, administras a los demás administradores." : "Aprueba veterinarios y suspende cuentas."}/>
        {acceso.isLoading && <EsqueletoLista />}
        {sinPermiso && <Aviso variante="peligro" titulo="Sin acceso"><p>Esta sección es solo para administradores.</p></Aviso>}
        {acceso.isError && !sinPermiso && <AvisoError alReintentar={() => acceso.refetch()}/>}
        {acceso.isSuccess && (<>
          <div role="tablist" aria-label="Secciones" className="mb-6 flex gap-2 border-b border-border">
            {PESTANAS.map((p) => (<button key={p.id} type="button" role="tab" aria-selected={pestana === p.id} onClick={() => setPestana(p.id)} className={`-mb-px min-h-11 border-b-2 px-4 text-[15px] font-medium ${pestana === p.id ? "border-pine text-pine-ink" : "border-transparent text-ink-soft hover:text-ink"}`}>
                {p.etiqueta}
              </button>))}
          </div>
          {pestana === "veterinarios" ? <SeccionVeterinarios /> : <SeccionDuenos esGeneral={esGeneral} />}
        </>)}
      </main>
    </div>);
}

/** Enlace del panel del dueño al de administración; solo aparece si la cuenta es de administrador. */
export function EnlaceAdministracion() {
    const acceso = useQuery({ queryKey: ["admin", "yo"], queryFn: () => api.get("/admin/yo"), retry: false, staleTime: 5 * 60_000 });
    if (acceso.data?.administrador !== true) return null;
    return (<Link to="/admin" className={claseBoton({ variante: "secundaria", tamano: "sm" })}>
      <ShieldCheck className="h-4 w-4" aria-hidden="true"/> Administración
    </Link>);
}
