// @vitest-environment jsdom
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { cleanup, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { api, ErrorApi } from "../../api/client";
import { obtenerToken } from "../../lib/auth-storage";
import { olvidarProveedor } from "../../lib/sesion";
import { PaginaInicioSesion } from "./login-page";
import { PaginaRegistro } from "./register-page";
import { PaginaVerificacionCorreo } from "./verify-page";

const CONTRASENA = "Clave-Segura-2026!";
const cliente = {
    registrar: vi.fn(async () => {}),
    confirmar: vi.fn(async () => {}),
    entrar: vi.fn(async () => ({ acceso: "sin-grupo", identidad: "identidad", renovar: async () => "con-grupo", guardar: () => {} })),
};
vi.mock("../../lib/sesion/cognito-cliente", () => ({ crearClienteCognito: () => cliente }));
vi.mock("../../api/client", async (original) => ({ ...(await original()), api: { post: vi.fn(), get: vi.fn() } }));

function montar(ruta, estado) {
    const consultas = new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } });
    return render(
        <QueryClientProvider client={consultas}>
            <MemoryRouter initialEntries={[{ pathname: ruta, state: estado }]}>
                <Routes>
                    <Route path="/register" element={<PaginaRegistro />} />
                    <Route path="/login" element={<PaginaInicioSesion />} />
                    <Route path="/verificar" element={<PaginaVerificacionCorreo />} />
                    <Route path="/dashboard" element={<p>panel del dueño</p>} />
                </Routes>
            </MemoryRouter>
        </QueryClientProvider>,
    );
}
async function llenarDatos() {
    await userEvent.type(screen.getByLabelText("Nombres"), "Ana");
    await userEvent.type(screen.getByLabelText("Apellidos"), "Torres");
    await userEvent.type(screen.getByLabelText(/Número de DNI/), "12345678");
    await userEvent.click(screen.getByRole("checkbox"));
}

// La primera pantalla carga el proveedor de Cognito bajo demanda: con toda la suite en paralelo tarda más de 1 s.
const ESPERA = { timeout: 5000 };

beforeEach(() => {
    localStorage.clear();
    olvidarProveedor();
    api.post.mockReset();
    api.get.mockResolvedValue({ autenticacion: { proveedor: "cognito", idGrupoUsuarios: "us-east-2_x", idCliente: "c" } });
    Object.values(cliente).forEach((f) => f.mockClear());
});
afterEach(cleanup);

describe("pantallas de sesión en un entorno con Cognito", { timeout: 20_000 }, () => {
    it("registro, código y cuenta creada: termina en el panel con sesión", async () => {
        api.post.mockImplementation(async (ruta) => {
            if (ruta === "/auth/cognito/vincular") throw new ErrorApi("sin cuenta", 404);
            return { vinculada: true, rol: "dueno" };
        });
        montar("/register");
        await llenarDatos();
        await userEvent.type(screen.getByLabelText("Correo"), "ana@example.com");
        await userEvent.type(screen.getByLabelText("Contraseña"), CONTRASENA);
        await userEvent.type(screen.getByLabelText(/Confirmar contraseña|Repite/i), CONTRASENA);
        await userEvent.click(screen.getByRole("button", { name: "Crear cuenta" }));

        await userEvent.type(await screen.findByLabelText("Código", {}, ESPERA), "123456");
        expect(api.post).not.toHaveBeenCalled();
        await userEvent.click(screen.getByRole("button", { name: "Verificar" }));

        await waitFor(() => expect(screen.getByText("panel del dueño")).toBeTruthy(), ESPERA);
        const [, registro] = api.post.mock.calls.find(([ruta]) => ruta === "/auth/cognito/registro");
        expect(registro.datos).toMatchObject({ nombres: "Ana", numeroDocumento: "12345678", aceptaTratamientoDatos: true });
        expect(JSON.stringify(api.post.mock.calls)).not.toContain(CONTRASENA);
        expect(obtenerToken()).toBe("con-grupo");
    });

    it("quien entra sin tener cuenta completa sus datos sin volver a escribir la contraseña", async () => {
        api.post.mockImplementation(async (ruta) => {
            if (ruta === "/auth/cognito/vincular") throw new ErrorApi("sin cuenta", 404);
            return { vinculada: true, rol: "dueno" };
        });
        montar("/login");
        await userEvent.type(screen.getByLabelText("Correo"), "ana@example.com");
        await userEvent.type(screen.getByLabelText("Contraseña"), CONTRASENA);
        await userEvent.click(screen.getByRole("button", { name: "Entrar" }));

        expect(await screen.findByRole("heading", { name: "Registro de dueño" }, ESPERA)).toBeTruthy();
        expect(screen.getByRole("status").textContent).toMatch(/Completa tus datos/);
        expect(screen.queryByLabelText("Contraseña")).toBeNull();
        expect(screen.getByLabelText("Correo").readOnly).toBe(true);
        await llenarDatos();
        await userEvent.click(screen.getByRole("button", { name: "Crear cuenta" }));

        await waitFor(() => expect(screen.getByText("panel del dueño")).toBeTruthy(), ESPERA);
        expect(cliente.registrar).not.toHaveBeenCalled();
        expect(obtenerToken()).toBe("con-grupo");
    });
});
