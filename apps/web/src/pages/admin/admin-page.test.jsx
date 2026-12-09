// @vitest-environment jsdom
import "fake-indexeddb/auto";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { cleanup, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { MemoryRouter } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { api, ErrorApi } from "../../api/client";
import { EnlaceAdministracion, PaginaAdministracion } from "./admin-page";

vi.mock("../../api/client", async (original) => ({ ...(await original()), api: { get: vi.fn(), post: vi.fn() } }));

const vet = (id, estado, extra = {}) => ({ id, estado, pais: "PE", autoridadEmisora: "CMVP", numeroLicencia: `CMVP-${id}`, identificadorFiscal: null, razonSocial: `Clínica ${id}`, correo: `${id}@vet.test`, verificadoEn: null, ...extra });
const dueno = (id, extra = {}) => ({ id, nombres: "Ana", apellidos: `Prueba ${id}`, correo: `${id}@dueno.test`, creadoEn: "2026-12-01T10:00:00.000Z", suspendidoEn: null, esAdministrador: false, esAdministradorGeneral: false, mascotas: 2, ...extra });

function montar(elemento = <PaginaAdministracion />) {
    const cliente = new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } });
    return render(<QueryClientProvider client={cliente}><MemoryRouter>{elemento}</MemoryRouter></QueryClientProvider>);
}

beforeEach(() => {
    vi.spyOn(window, "confirm").mockReturnValue(true);
    api.get.mockReset().mockImplementation(async (ruta) => {
        if (ruta === "/admin/yo") return { administrador: true, general: false };
        if (ruta.startsWith("/admin/veterinarios")) return [vet("a1", "pendiente"), vet("b2", "aprobado")];
        if (ruta === "/admin/duenos") return [dueno("d1"), dueno("d2", { suspendidoEn: "2026-12-08T00:00:00.000Z" }), dueno("ad", { esAdministrador: true })];
        return [];
    });
    api.post.mockReset().mockResolvedValue({});
});
afterEach(cleanup);

describe("panel de administración", () => {
    it("un usuario sin permiso ve el aviso y no la lista", async () => {
        api.get.mockImplementation(async () => { throw new ErrorApi("Solo un administrador puede hacer esto", 403); });
        montar();
        await waitFor(() => expect(screen.getByText("Esta sección es solo para administradores.")).toBeTruthy());
        expect(screen.queryByRole("tab", { name: "Veterinarios" })).toBeNull();
    });

    it("lista los veterinarios con las acciones que corresponden a su estado", async () => {
        montar();
        await waitFor(() => expect(screen.getByText("Clínica a1")).toBeTruthy());
        expect(screen.getByRole("button", { name: "Aprobar a Clínica a1" })).toBeTruthy();
        expect(screen.getByRole("button", { name: "Rechazar a Clínica a1" })).toBeTruthy();
        expect(screen.getByRole("button", { name: "Revocar a Clínica b2" })).toBeTruthy();
        expect(screen.queryByRole("button", { name: "Aprobar a Clínica b2" })).toBeNull();
    });

    it("aprobar manda el estado nuevo; revocar pide confirmación y no actúa si se cancela", async () => {
        const usuario = userEvent.setup();
        montar();
        await usuario.click(await screen.findByRole("button", { name: "Aprobar a Clínica a1" }));
        await waitFor(() => expect(api.post).toHaveBeenCalledWith("/admin/veterinarios/a1/estado", { estado: "aprobado" }));
        api.post.mockClear();
        window.confirm.mockReturnValueOnce(false);
        await usuario.click(screen.getByRole("button", { name: "Revocar a Clínica b2" }));
        expect(api.post).not.toHaveBeenCalled();
        await usuario.click(screen.getByRole("button", { name: "Revocar a Clínica b2" }));
        await waitFor(() => expect(api.post).toHaveBeenCalledWith("/admin/veterinarios/b2/estado", { estado: "rechazado" }));
    });

    it("el filtro deja solo los veterinarios de ese estado", async () => {
        const usuario = userEvent.setup();
        montar();
        await usuario.selectOptions(await screen.findByLabelText("Mostrar"), "pendiente");
        expect(screen.getByText("Clínica a1")).toBeTruthy();
        expect(screen.queryByText("Clínica b2")).toBeNull();
        await usuario.selectOptions(screen.getByLabelText("Mostrar"), "rechazado");
        expect(screen.getByText("No hay veterinarios en esta lista.")).toBeTruthy();
    });

    it("muestra el error de la API cuando un cambio falla", async () => {
        api.post.mockRejectedValue(new ErrorApi("El veterinario no existe", 404));
        const usuario = userEvent.setup();
        montar();
        await usuario.click(await screen.findByRole("button", { name: "Aprobar a Clínica a1" }));
        await waitFor(() => expect(screen.getByText("El veterinario no existe")).toBeTruthy());
    });

    it("dueños: suspender, reactivar, y los administradores no tienen botón", async () => {
        const usuario = userEvent.setup();
        montar();
        await usuario.click(await screen.findByRole("tab", { name: "Dueños" }));
        await waitFor(() => expect(screen.getByText("Ana Prueba d1")).toBeTruthy());
        expect(screen.getAllByText("Suspendido")).toHaveLength(1);
        const filaAdmin = screen.getByText("Ana Prueba ad").closest("li");
        expect(within(filaAdmin).queryByRole("button")).toBeNull();
        await usuario.click(screen.getByRole("button", { name: "Suspender a Ana Prueba d1" }));
        await waitFor(() => expect(api.post).toHaveBeenCalledWith("/admin/duenos/d1/suspension", { suspendido: true }));
        await usuario.click(screen.getByRole("button", { name: "Reactivar a Ana Prueba d2" }));
        await waitFor(() => expect(api.post).toHaveBeenCalledWith("/admin/duenos/d2/suspension", { suspendido: false }));
    });
});

describe("administrador general", () => {
    const comoGeneral = () => {
        const base = api.get.getMockImplementation();
        api.get.mockImplementation(async (ruta) => (ruta === "/admin/yo" ? { administrador: true, general: true } : ruta === "/admin/duenos"
            ? [dueno("d1"), dueno("ad", { esAdministrador: true }), dueno("g1", { esAdministrador: true, esAdministradorGeneral: true })]
            : base(ruta)));
    };

    it("el administrador común no ve botones para administrar a otros administradores", async () => {
        api.get.mockImplementation(async (ruta) => (ruta === "/admin/duenos" ? [dueno("d1"), dueno("ad", { esAdministrador: true })] : ruta === "/admin/yo" ? { administrador: true, general: false } : []));
        const usuario = userEvent.setup();
        montar();
        await usuario.click(await screen.findByRole("tab", { name: "Dueños" }));
        await screen.findByText("Ana Prueba ad");
        expect(screen.queryByRole("button", { name: /Nombrar administrador/ })).toBeNull();
        expect(within(screen.getByText("Ana Prueba ad").closest("li")).queryByRole("button")).toBeNull();
    });

    it("el general nombra y quita administradores y suspende a otro administrador, pero no se toca a sí mismo", async () => {
        comoGeneral();
        const usuario = userEvent.setup();
        montar();
        expect(await screen.findByText(/Eres el administrador general/)).toBeTruthy();
        await usuario.click(screen.getByRole("tab", { name: "Dueños" }));
        await screen.findByText("Ana Prueba d1");
        expect(screen.getByText("Administrador general")).toBeTruthy();
        expect(within(screen.getByText("Ana Prueba g1").closest("li")).queryByRole("button")).toBeNull();
        await usuario.click(screen.getByRole("button", { name: "Nombrar administrador a Ana Prueba d1" }));
        await waitFor(() => expect(api.post).toHaveBeenCalledWith("/admin/duenos/d1/administrador", { administrador: true }));
        await usuario.click(screen.getByRole("button", { name: "Quitar el cargo de administrador a Ana Prueba ad" }));
        await waitFor(() => expect(api.post).toHaveBeenCalledWith("/admin/duenos/ad/administrador", { administrador: false }));
        await usuario.click(screen.getByRole("button", { name: "Suspender a Ana Prueba ad" }));
        await waitFor(() => expect(api.post).toHaveBeenCalledWith("/admin/duenos/ad/suspension", { suspendido: true }));
    });
});

describe("enlace desde el panel del dueño", () => {
    it("aparece solo para administradores", async () => {
        montar(<EnlaceAdministracion />);
        await waitFor(() => expect(screen.getByRole("link", { name: /Administración/ }).getAttribute("href")).toBe("/admin"));
        cleanup();
        api.get.mockImplementation(async () => { throw new ErrorApi("Solo un administrador puede hacer esto", 403); });
        montar(<EnlaceAdministracion />);
        await waitFor(() => expect(api.get).toHaveBeenCalled());
        expect(screen.queryByRole("link", { name: /Administración/ })).toBeNull();
    });
});
