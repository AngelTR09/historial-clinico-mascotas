import { createRemoteJWKSet, jwtVerify } from "jose";
import { ErrorConflicto, ErrorNoAutorizado, ErrorServicioNoDisponible } from "../../domain/errors.js";

/** Grupo del user pool que corresponde a cada rol (variable `grupos` del módulo `identidad`). */
export const GRUPO_POR_ROL = { dueno: "duenos", veterinario: "veterinarios" };

// Fallos al traer las claves públicas: no dicen nada sobre el token.
const CODIGOS_SIN_CLAVES = new Set(["ERR_JWKS_TIMEOUT", "ERR_JWKS_INVALID", "ERR_JOSE_GENERIC"]);

function noSePudoComprobar(error) {
    return CODIGOS_SIN_CLAVES.has(error?.code) || !String(error?.code ?? "").startsWith("ERR_J");
}

/**
 * `PuertoAutenticacion` sobre Cognito (RNF 03 y 06). La API no inicia sesiones: la persona entra en Cognito y
 * manda su token de acceso; aquí se comprueban firma (claves públicas del pool), emisor, vencimiento, tipo,
 * cliente y grupo, y se traduce el `sub` a la cuenta vinculada en la base.
 *
 * El acceso del veterinario a una mascota (RN 10, nace de escanear su QR) no es una sesión de Cognito: lo sigue
 * firmando la propia API a través de `accesoVeterinario`.
 */
export class AdaptadorAutenticacionCognito {
    emisor;
    idCliente;
    claves;
    buscarCuenta;
    accesoVeterinario;
    idGrupoUsuarios;
    agregarAGrupo;
    constructor({ emisor, idCliente, buscarCuenta, accesoVeterinario, idGrupoUsuarios, agregarAGrupo, claves }) {
        if (!emisor || !idCliente || !buscarCuenta || !accesoVeterinario || !idGrupoUsuarios || !agregarAGrupo) {
            throw new Error("AdaptadorAutenticacionCognito necesita emisor, idCliente, buscarCuenta, accesoVeterinario, idGrupoUsuarios y agregarAGrupo");
        }
        this.idGrupoUsuarios = idGrupoUsuarios;
        this.agregarAGrupo = agregarAGrupo;
        this.emisor = emisor;
        this.idCliente = idCliente;
        this.buscarCuenta = buscarCuenta;
        this.accesoVeterinario = accesoVeterinario;
        this.claves = claves ?? createRemoteJWKSet(new URL(`${emisor}/.well-known/jwks.json`), { timeoutDuration: 3000 });
    }
    async #verificar(token, uso, opciones = {}) {
        let payload;
        try {
            ({ payload } = await jwtVerify(token, this.claves, { issuer: this.emisor, algorithms: ["RS256"], requiredClaims: ["exp", "sub"], ...opciones }));
        }
        catch (error) {
            if (noSePudoComprobar(error)) {
                console.error("[auth] no se pudieron obtener las claves de Cognito:", error.message);
                throw new ErrorServicioNoDisponible();
            }
            throw new ErrorNoAutorizado("Token inválido o expirado");
        }
        if (payload.token_use !== uso) {
            throw new ErrorNoAutorizado("Tipo de token incorrecto");
        }
        return payload;
    }
    /** El token de acceso no lleva `aud`: el cliente va en `client_id`. */
    async #verificarAcceso(token) {
        const payload = await this.#verificar(token, "access");
        if (payload.client_id !== this.idCliente) {
            throw new ErrorNoAutorizado("El token no corresponde a esta aplicación");
        }
        return payload;
    }
    async #idDeCuenta(token, rol) {
        const payload = await this.#verificarAcceso(token);
        const grupos = Array.isArray(payload["cognito:groups"]) ? payload["cognito:groups"] : [];
        if (!grupos.includes(GRUPO_POR_ROL[rol])) {
            throw new ErrorNoAutorizado("El token no corresponde a este rol");
        }
        const { sub } = payload;
        let id;
        try {
            id = await this.buscarCuenta(rol, sub);
        }
        catch (error) {
            console.error("[auth] no se pudo buscar la cuenta vinculada:", error.message);
            throw new ErrorServicioNoDisponible();
        }
        if (!id) {
            throw new ErrorNoAutorizado("El usuario no está vinculado a ninguna cuenta");
        }
        return id;
    }
    async verifyOwnerToken(token) {
        return { idDueno: await this.#idDeCuenta(token, "dueno") };
    }
    async verifyVetToken(token) {
        return { idVeterinario: await this.#idDeCuenta(token, "veterinario") };
    }
    /**
     * Para vincular o crear una cuenta: comprueba el token de acceso y el de identidad, que es el que trae el
     * correo verificado. Los dos deben ser del mismo usuario. Aquí no se exige grupo: un usuario recién
     * confirmado todavía no tiene ninguno y lo recibe al quedar vinculado (`asignarGrupo`).
     */
    async verificarIdentidad({ tokenAcceso, tokenIdentidad }) {
        const acceso = await this.#verificarAcceso(tokenAcceso);
        const identidad = await this.#verificar(tokenIdentidad, "id", { audience: this.idCliente });
        const verificado = identidad.email_verified === true || identidad.email_verified === "true";
        if (identidad.sub !== acceso.sub || typeof identidad.email !== "string" || !verificado) {
            throw new ErrorNoAutorizado("La identidad no tiene un correo verificado o no coincide con la sesión");
        }
        const usuario = typeof acceso.username === "string" ? acceso.username : acceso.sub;
        return { sub: acceso.sub, correo: identidad.email, usuario };
    }
    /** Pone al usuario en el grupo de su rol. Solo se llama después de vincularlo a una cuenta de ese rol. */
    async asignarGrupo({ usuario, rol }) {
        try {
            await this.agregarAGrupo(usuario, GRUPO_POR_ROL[rol]);
        }
        catch (error) {
            console.error("[auth] no se pudo asignar el grupo en Cognito:", error.message);
            throw new ErrorServicioNoDisponible();
        }
    }
    /** Datos públicos que la web necesita para iniciar sesión contra el user pool. */
    configuracionWeb() {
        return { proveedor: "cognito", idGrupoUsuarios: this.idGrupoUsuarios, idCliente: this.idCliente };
    }
    async issueOwnerToken() {
        throw new ErrorConflicto("La sesión se inicia con Cognito");
    }
    async issueVetToken() {
        throw new ErrorConflicto("La sesión se inicia con Cognito");
    }
    async issueVetPetAccessToken(idVeterinario, idMascota) {
        return this.accesoVeterinario.issueVetPetAccessToken(idVeterinario, idMascota);
    }
    async verifyVetPetAccessToken(token) {
        return this.accesoVeterinario.verifyVetPetAccessToken(token);
    }
}
