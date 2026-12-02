// @vitest-environment jsdom
import { beforeEach, describe, expect, it, vi } from "vitest";
import { ErrorApi, esFalloTransitorio } from "../../api/client";
import { obtenerToken, obtenerTokenVeterinario } from "../auth-storage";
import { crearProveedorCognito, ErrorPerfilPendiente } from "./cognito";

const CONTRASENA = "Clave-Segura-2026!";
const deCognito = (code, message = code) => Object.assign(new Error(message), { code });

function montar({ cliente = {}, respuestas = {} } = {}) {
    const sesion = { acceso: "acceso-sin-grupo", identidad: "token-identidad", renovar: vi.fn(async () => "acceso-con-grupo"), guardar: vi.fn() };
    const clienteFalso = {
        registrar: vi.fn(async () => {}),
        confirmar: vi.fn(async () => {}),
        reenviar: vi.fn(async () => {}),
        entrar: vi.fn(async () => sesion),
        renovar: vi.fn(async () => "acceso-renovado"),
        salir: vi.fn(async () => {}),
        olvidar: vi.fn(),
        ...cliente,
    };
    const api = {
        post: vi.fn(async (ruta) => {
            const respuesta = respuestas[ruta] ?? { vinculada: true, rol: "dueno" };
            if (respuesta instanceof Error) throw respuesta;
            return respuesta;
        }),
    };
    return { proveedor: crearProveedorCognito({ api, cliente: clienteFalso }), cliente: clienteFalso, api, sesion };
}
const sinCuenta = new ErrorApi("No hay una cuenta verificada con ese correo para este rol", 404);

beforeEach(() => localStorage.clear());

describe("inicio de sesión con Cognito", () => {
    it("la contraseña va solo a Cognito y se guarda el token renovado, que ya trae el grupo", async () => {
        const { proveedor, cliente, api, sesion } = montar();
        const resultado = await proveedor.iniciarSesion({ correo: "ana@example.com", contrasena: CONTRASENA });
        expect(cliente.entrar).toHaveBeenCalledWith("ana@example.com", CONTRASENA);
        expect(api.post).toHaveBeenCalledWith("/auth/cognito/vincular", { rol: undefined, tokenIdentidad: "token-identidad" }, { token: "acceso-sin-grupo" });
        expect(JSON.stringify(api.post.mock.calls)).not.toContain(CONTRASENA);
        expect(resultado).toEqual({ token: "acceso-con-grupo", rol: "dueno" });
        expect(sesion.guardar).toHaveBeenCalledWith("dueno");
        expect(obtenerToken()).toBe("acceso-con-grupo");
        expect(obtenerTokenVeterinario()).toBeNull();
    });

    it("el veterinario queda con su propia sesión", async () => {
        const { proveedor } = montar({ respuestas: { "/auth/cognito/vincular": { vinculada: true, rol: "veterinario" } } });
        await proveedor.iniciarSesion({ correo: "vet@example.com", contrasena: CONTRASENA }, { rol: "veterinario" });
        expect(obtenerTokenVeterinario()).toBe("acceso-con-grupo");
        expect(obtenerToken()).toBeNull();
    });

    it("sin cuenta en la aplicación pide completar el perfil y no guarda sesión", async () => {
        const { proveedor, sesion } = montar({ respuestas: { "/auth/cognito/vincular": sinCuenta } });
        const error = await proveedor.iniciarSesion({ correo: "ana@example.com", contrasena: CONTRASENA }).catch((e) => e);
        expect(error).toBeInstanceOf(ErrorPerfilPendiente);
        expect(sesion.guardar).not.toHaveBeenCalled();
        expect(obtenerToken()).toBeNull();
    });

    it.each([["NotAuthorizedException"], ["UserNotFoundException"]])("%s se muestra igual: no revela si el correo existe", async (code) => {
        const { proveedor } = montar({ cliente: { entrar: async () => { throw deCognito(code); } } });
        await expect(proveedor.iniciarSesion({ correo: "a@example.com", contrasena: "x" })).rejects.toMatchObject({ status: 401, message: "Credenciales inválidas" });
    });

    it("un usuario sin confirmar puede ir a la pantalla del código y entrar con la contraseña que escribió", async () => {
        const { proveedor } = montar({ cliente: { entrar: async () => { throw deCognito("UserNotConfirmedException"); } } });
        const error = await proveedor.iniciarSesion({ correo: "a@example.com", contrasena: CONTRASENA }).catch((e) => e);
        expect(error).toMatchObject({ status: 403, datos: { rol: "dueno", estado: { contrasena: CONTRASENA, rolPorDescubrir: true } } });
        expect(error.message).toMatch(/verificar/);
    });

    it("sin red el error es pasajero (503), no 'credenciales inválidas'", async () => {
        const { proveedor } = montar({ cliente: { entrar: async () => { throw deCognito("NetworkError"); } } });
        const error = await proveedor.iniciarSesion({ correo: "a@example.com", contrasena: "x" }).catch((e) => e);
        expect(error.status).toBe(503);
        expect(esFalloTransitorio(error)).toBe(true);
    });
});

describe("alta con Cognito", () => {
    const formulario = { correo: " Ana@Example.com ", contrasena: CONTRASENA, nombres: "Ana", numeroDocumento: "12345678" };

    it("registra en Cognito y deja los datos del perfil para después de confirmar, sin llamar a la API", async () => {
        const { proveedor, cliente, api } = montar();
        const estado = await proveedor.registrar("dueno", formulario);
        expect(cliente.registrar).toHaveBeenCalledWith("ana@example.com", CONTRASENA);
        expect(estado).toEqual({ contrasena: CONTRASENA, datos: { nombres: "Ana", numeroDocumento: "12345678" } });
        expect(api.post).not.toHaveBeenCalled();
    });

    it("si el correo ya está en Cognito no reenvía el código (confirmaría el registro de quien lo inició)", async () => {
        const { proveedor, cliente } = montar({ cliente: { registrar: async () => { throw deCognito("UsernameExistsException"); } } });
        await expect(proveedor.registrar("dueno", formulario)).rejects.toMatchObject({ status: 409 });
        expect(cliente.reenviar).not.toHaveBeenCalled();
    });

    it("confirmar, entrar y crear la cuenta con los datos del formulario", async () => {
        const { proveedor, cliente, api } = montar({ respuestas: { "/auth/cognito/vincular": sinCuenta, "/auth/cognito/registro": { vinculada: true, rol: "dueno" } } });
        const datos = { nombres: "Ana" };
        const resultado = await proveedor.verificar({ rol: "dueno", correo: "ana@example.com", codigo: "123456", contrasena: CONTRASENA, datos });
        expect(cliente.confirmar).toHaveBeenCalledWith("ana@example.com", "123456");
        expect(api.post).toHaveBeenCalledWith("/auth/cognito/registro", { rol: "dueno", tokenIdentidad: "token-identidad", datos }, { token: "acceso-sin-grupo" });
        expect(resultado).toEqual({ token: "acceso-con-grupo", rol: "dueno" });
    });

    it.each([[409, "Ya existe una cuenta registrada con este documento"], [400, "Datos de entrada inválidos"]])("si la API rechaza los datos (%s) vuelve al formulario con el motivo", async (estado, mensaje) => {
        const { proveedor } = montar({ respuestas: { "/auth/cognito/vincular": sinCuenta, "/auth/cognito/registro": new ErrorApi(mensaje, estado) } });
        const error = await proveedor.verificar({ rol: "veterinario", correo: "v@example.com", codigo: "123456", contrasena: CONTRASENA, datos: {} }).catch((e) => e);
        expect(error).toBeInstanceOf(ErrorPerfilPendiente);
        expect(error).toMatchObject({ rol: "veterinario", motivo: mensaje });
    });

    it("un código equivocado no intenta entrar", async () => {
        const { proveedor, cliente } = montar({ cliente: { confirmar: async () => { throw deCognito("CodeMismatchException"); } } });
        await expect(proveedor.verificar({ rol: "dueno", correo: "a@example.com", codigo: "000000", contrasena: CONTRASENA })).rejects.toMatchObject({ status: 401, message: "Código inválido o vencido" });
        expect(cliente.entrar).not.toHaveBeenCalled();
    });

    it("si ya estaba confirmado (falló el paso siguiente) continúa", async () => {
        const { proveedor } = montar({ cliente: { confirmar: async () => { throw deCognito("NotAuthorizedException", "User cannot be confirmed. Current status is CONFIRMED"); } } });
        await expect(proveedor.verificar({ rol: "dueno", correo: "a@example.com", codigo: "123456", contrasena: CONTRASENA })).resolves.toMatchObject({ rol: "dueno" });
    });

    it("sin la contraseña a mano confirma y no abre sesión", async () => {
        const { proveedor, cliente } = montar();
        await expect(proveedor.verificar({ rol: "dueno", correo: "a@example.com", codigo: "123456" })).resolves.toEqual({ token: null, rol: "dueno" });
        expect(cliente.entrar).not.toHaveBeenCalled();
    });

    it("reenviar responde igual exista o no la cuenta, pero sí avisa si no hay servicio", async () => {
        const inexistente = montar({ cliente: { reenviar: async () => { throw deCognito("UserNotFoundException"); } } });
        await expect(inexistente.proveedor.reenviarCodigo({ correo: "a@example.com" })).resolves.toBeUndefined();
        const caido = montar({ cliente: { reenviar: async () => { throw deCognito("NetworkError"); } } });
        await expect(caido.proveedor.reenviarCodigo({ correo: "a@example.com" })).rejects.toMatchObject({ status: 503 });
    });
});

describe("renovación y cierre de la sesión", () => {
    it("dos llamadas a la vez comparten una sola renovación", async () => {
        localStorage.setItem("hcm.token", "viejo");
        const { proveedor, cliente } = montar();
        const [a, b] = await Promise.all([proveedor.renovar("dueno"), proveedor.renovar("dueno")]);
        expect([a, b]).toEqual(["acceso-renovado", "acceso-renovado"]);
        expect(cliente.renovar).toHaveBeenCalledTimes(1);
        expect(obtenerToken()).toBe("acceso-renovado");
    });

    it("si Cognito ya no reconoce la sesión, se borra", async () => {
        localStorage.setItem("hcm.token", "viejo");
        const { proveedor, cliente } = montar({ cliente: { renovar: async () => { throw deCognito("NotAuthorizedException"); } } });
        await expect(proveedor.renovar("dueno")).resolves.toBeNull();
        expect(obtenerToken()).toBeNull();
        expect(cliente.olvidar).toHaveBeenCalledWith("dueno");
    });

    it("sin red conserva la sesión y el fallo se puede reintentar (la cola sin conexión no pierde nada)", async () => {
        localStorage.setItem("hcm.token", "viejo");
        const { proveedor } = montar({ cliente: { renovar: async () => { throw deCognito("NetworkError"); } } });
        const error = await proveedor.renovar("dueno").catch((e) => e);
        expect(esFalloTransitorio(error)).toBe(true);
        expect(obtenerToken()).toBe("viejo");
    });

    it("una renovación que termina después de cerrar sesión no la vuelve a abrir", async () => {
        localStorage.setItem("hcm.token", "viejo");
        const { proveedor } = montar({ cliente: { renovar: async () => (localStorage.removeItem("hcm.token"), "tarde") } });
        await expect(proveedor.renovar("dueno")).resolves.toBeNull();
        expect(obtenerToken()).toBeNull();
    });
});
