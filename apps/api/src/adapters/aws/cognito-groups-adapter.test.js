import { describe, expect, it } from "vitest";
import { crearAsignadorDeGrupos } from "./cognito-groups-adapter.js";

describe("asignador de grupos de Cognito", () => {
    it("pide AdminAddUserToGroup en el user pool configurado", async () => {
        const comandos = [];
        const agregar = crearAsignadorDeGrupos({ idGrupoUsuarios: "us-east-2_x", cliente: { send: async (comando) => void comandos.push(comando) } });
        await agregar("usuario-1", "duenos");
        expect(comandos).toHaveLength(1);
        expect(comandos[0].constructor.name).toBe("AdminAddUserToGroupCommand");
        expect(comandos[0].input).toEqual({ UserPoolId: "us-east-2_x", Username: "usuario-1", GroupName: "duenos" });
    });

    it("sin user pool no se crea", () => {
        expect(() => crearAsignadorDeGrupos({})).toThrow(/COGNITO_GRUPO/);
    });
});
