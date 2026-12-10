// @vitest-environment jsdom
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { cleanup, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { MemoryRouter } from "react-router-dom";
import { afterEach, describe, expect, it, vi } from "vitest";
import { api } from "../../api/client";
import { PaginaOlvideContrasena } from "./forgot-password-page";

vi.mock("../../api/client", async (original) => ({ ...(await original()), api: { post: vi.fn(async () => ({})), get: vi.fn(async () => ({ autenticacion: { proveedor: "local" } })) } }));

afterEach(cleanup);

describe("PaginaOlvideContrasena", () => {
    it("pide el código al correo y con él guarda la contraseña nueva", async () => {
        render(
            <QueryClientProvider client={new QueryClient({ defaultOptions: { mutations: { retry: false } } })}>
                <MemoryRouter>
                    <PaginaOlvideContrasena />
                </MemoryRouter>
            </QueryClientProvider>,
        );
        await userEvent.type(screen.getByLabelText("Correo"), "ana@example.com");
        await userEvent.click(screen.getByRole("button", { name: "Enviarme el código" }));

        await waitFor(() => expect(screen.getByLabelText("Código")).toBeTruthy());
        expect(api.post).toHaveBeenCalledWith("/auth/forgot-password", { correo: "ana@example.com" }, { token: null });

        await userEvent.type(screen.getByLabelText("Código"), "123456");
        await userEvent.type(screen.getByLabelText("Contraseña nueva"), "Otra-Clave-Segura-2027!");
        await userEvent.type(screen.getByLabelText("Repite la contraseña nueva"), "Otra-Clave-Segura-2027!");
        await userEvent.click(screen.getByRole("button", { name: "Guardar contraseña" }));

        await waitFor(() => expect(screen.getByRole("link", { name: "Iniciar sesión" })).toBeTruthy());
        expect(api.post).toHaveBeenCalledWith("/auth/reset-password", { correo: "ana@example.com", codigo: "123456", contrasenaNueva: "Otra-Clave-Segura-2027!" }, { token: null });
    });
});
