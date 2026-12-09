import "../env.js";
import { eq, sql } from "drizzle-orm";
import { db } from "./client.js";
import { duenos } from "./schema.js";

/**
 * Marca una cuenta de dueño como administradora, o le quita la marca con `--quitar`. Con `--general` la
 * hace el administrador general (hay uno solo: antes hay que quitarle el cargo al actual con `--quitar`).
 * Sin argumentos lista a los administradores. La cuenta ya tiene que existir (se registra como cualquier dueño).
 *
 *   pnpm --filter @hcm/api db:hacer-admin correo@ejemplo.com [--general | --quitar]
 */
const [correo, opcion] = process.argv.slice(2);
if (!correo) {
    const administradores = await db.select({ correo: duenos.correo, nombres: duenos.nombres, general: duenos.esAdministradorGeneral }).from(duenos).where(eq(duenos.esAdministrador, true));
    console.log(administradores.length === 0 ? "No hay administradores." : administradores.map((a) => `${a.correo}\t${a.nombres}${a.general ? "\t(general)" : ""}`).join("\n"));
    process.exit(0);
}
const quitar = opcion === "--quitar";
const cambios = quitar ? { esAdministrador: false, esAdministradorGeneral: false } : opcion === "--general" ? { esAdministrador: true, esAdministradorGeneral: true } : { esAdministrador: true };
let marcados;
try {
    marcados = await db.update(duenos).set(cambios).where(sql `lower(${duenos.correo}) = ${correo.toLowerCase()}`).returning({ id: duenos.id });
}
catch (error) {
    if (error?.cause?.code === "23505" || error?.code === "23505") {
        console.error("Ya hay un administrador general. Quítale el cargo antes con --quitar.");
        process.exit(1);
    }
    throw error;
}
if (marcados.length === 0) {
    console.error(`No existe un dueño con el correo ${correo}.`);
    process.exit(1);
}
console.log(`${correo}: ${quitar ? "ya no es administrador" : opcion === "--general" ? "ahora es el administrador general" : "ahora es administrador"}.`);
process.exit(0);
