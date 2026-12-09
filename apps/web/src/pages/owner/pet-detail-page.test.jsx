// @vitest-environment jsdom
import "fake-indexeddb/auto";
import { sumarMesesIso } from "@hcm/shared";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { cleanup, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { afterEach, describe, expect, it, vi } from "vitest";
import { PaginaDetalleMascota } from "./pet-detail-page";

afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
});

const evento = (id, textoOriginal, fechaEvento) => ({ id, idMascota: "a1", tipo: "chequeo", fechaEvento, textoOriginal, nivelConfianza: "declarado", corrigeEventoId: null, creadoEn: "2026-03-01T15:00:00.000Z" });

describe("historial de la mascota", () => {
    it("marca como recordatorio lo fechado a futuro y deja elegir hasta un mes adelante", async () => {
        vi.stubGlobal("fetch", vi.fn(async (url) => {
            const cuerpo = String(url).includes("/health-events")
                ? [evento("e1", "Control pendiente", "2026-03-20"), evento("e2", "Control hecho", "2026-02-01")]
                : [{ id: "a1", nombre: "Mony", especie: "perro", estado: "activa", codigoPublico: "416316540-1", tokenQr: "tok" }];
            return new Response(JSON.stringify(cuerpo), { status: 200, headers: { "Content-Type": "application/json" } });
        }));
        const { container } = render(
            <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
                <MemoryRouter initialEntries={["/pets/a1"]}>
                    <Routes><Route path="/pets/:petId" element={<PaginaDetalleMascota />} /></Routes>
                </MemoryRouter>
            </QueryClientProvider>,
        );
        await waitFor(() => expect(screen.getByText(/Control pendiente/)).toBeTruthy());
        expect(screen.getAllByText("Recordatorio programado")).toHaveLength(1);
        const ahora = new Date();
        const hoyLocal = new Date(ahora.getTime() - ahora.getTimezoneOffset() * 60_000).toISOString().slice(0, 10);
        expect(container.querySelector('input[type="date"]').getAttribute("max")).toBe(sumarMesesIso(hoyLocal, 1));
    });
});
