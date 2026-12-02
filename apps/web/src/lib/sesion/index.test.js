// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { api } from "../../api/client";
import { establecerToken, obtenerToken } from "../auth-storage";
import { cerrarSesion, olvidarProveedor, proveedorSesion } from "./index";
import { tokenVigente } from "./vigente";

const renovar = vi.fn(async () => "token-renovado");
const salir = vi.fn(async () => {});
vi.mock("./cognito-cliente", () => ({ crearClienteCognito: () => ({ renovar: (...a) => renovar(...a), salir: (...a) => salir(...a), olvidar: () => {} }) }));
vi.mock("../../api/client", async (original) => ({ ...(await original()), api: { get: vi.fn(), post: vi.fn() } }));

const cognito = { autenticacion: { proveedor: "cognito", idGrupoUsuarios: "us-east-2_x", idCliente: "c" } };
const jwt = (reclamos) => `cabecera.${btoa(JSON.stringify(reclamos)).replace(/=+$/, "")}.firma`;
const enSegundos = (segundos) => Math.floor(Date.now() / 1000) + segundos;

beforeEach(() => {
    localStorage.clear();
    olvidarProveedor();
    api.get.mockReset();
    renovar.mockClear();
    salir.mockClear();
});
afterEach(() => olvidarProveedor());

describe("elección del proveedor de sesión", () => {
    it("lo decide la API y se pregunta una sola vez", async () => {
        api.get.mockResolvedValue({ autenticacion: { proveedor: "local" } });
        expect((await proveedorSesion()).tipo).toBe("local");
        await proveedorSesion();
        expect(api.get).toHaveBeenCalledTimes(1);
        expect(api.get).toHaveBeenCalledWith("/config", { token: null });
    });

    it("con Cognito carga su proveedor", async () => {
        api.get.mockResolvedValue(cognito);
        expect((await proveedorSesion()).tipo).toBe("cognito");
    });

    it("si la API no contesta no supone ninguno y vuelve a preguntar", async () => {
        api.get.mockRejectedValueOnce(new TypeError("fetch failed")).mockResolvedValue(cognito);
        await expect(proveedorSesion()).rejects.toThrow("fetch failed");
        expect((await proveedorSesion()).tipo).toBe("cognito");
    });
});

describe("token vigente", () => {
    it("uno que no está por vencer se usa tal cual, sin preguntar nada", async () => {
        const token = jwt({ sub: "s1", exp: enSegundos(3000) });
        establecerToken(token);
        expect(await tokenVigente(token)).toBe(token);
        expect(api.get).not.toHaveBeenCalled();
    });

    it("uno que no es un JWT o no es de una sesión guardada no se toca", async () => {
        expect(await tokenVigente("token-de-prueba")).toBe("token-de-prueba");
        const ajeno = jwt({ sub: "otro", exp: enSegundos(5) });
        establecerToken(jwt({ sub: "s1", exp: enSegundos(3000) }));
        expect(await tokenVigente(ajeno)).toBe(ajeno);
        expect(api.get).not.toHaveBeenCalled();
    });

    it("con Cognito, uno por vencer se renueva", async () => {
        api.get.mockResolvedValue(cognito);
        const token = jwt({ sub: "s1", exp: enSegundos(10) });
        establecerToken(token);
        expect(await tokenVigente(token)).toBe("token-renovado");
        expect(renovar).toHaveBeenCalledWith("dueno");
        expect(obtenerToken()).toBe("token-renovado");
    });

    it("una pantalla con el token viejo usa el que ya se renovó", async () => {
        const nuevo = jwt({ sub: "s1", exp: enSegundos(3000) });
        establecerToken(nuevo);
        expect(await tokenVigente(jwt({ sub: "s1", exp: enSegundos(-10) }))).toBe(nuevo);
        expect(renovar).not.toHaveBeenCalled();
    });

    it("con la sesión local no hay renovación", async () => {
        api.get.mockResolvedValue({ autenticacion: { proveedor: "local" } });
        const token = jwt({ sub: "s1", exp: enSegundos(10) });
        establecerToken(token);
        expect(await tokenVigente(token)).toBe(token);
    });
});

describe("cerrar sesión", () => {
    it("borra el token de inmediato y revoca en Cognito", async () => {
        api.get.mockResolvedValue(cognito);
        establecerToken("t");
        const hecho = cerrarSesion("dueno");
        expect(obtenerToken()).toBeNull();
        await hecho;
        expect(salir).toHaveBeenCalledWith("dueno");
    });

    it("sin conexión igual queda cerrada en el navegador", async () => {
        api.get.mockRejectedValue(new TypeError("fetch failed"));
        establecerToken("t");
        await expect(cerrarSesion("dueno")).resolves.toBeUndefined();
        expect(obtenerToken()).toBeNull();
    });
});
