import "../env.js";
import { eq, sql } from "drizzle-orm";
import { db } from "./client.js";
import { duenos } from "./schema.js";

/**
 * Marca una cuenta de dueño como administradora, o le quita la marca con `--quitar`. Sin argumentos lista
 * a los administradores. La cuenta ya tiene que existir (se registra como cualquier dueño).
 *
 *   pnpm --filter @hcm/api db:hacer-admin correo@ejemplo.com
 */
const [correo, opcion] = process.argv.slice(2);
if (!correo) {
    const administradores = await db.select({ correo: duenos.correo, nombres: duenos.nombres }).from(duenos).where(eq(duenos.esAdministrador, true));
    console.log(administradores.length === 0 ? "No hay administradores." : administradores.map((a) => `${a.correo}\t${a.nombres}`).join("\n"));
    process.exit(0);
}
const marcados = await db
    .update(duenos)
    .set({ esAdministrador: opcion !== "--quitar" })
    .where(sql `lower(${duenos.correo}) = ${correo.toLowerCase()}`)
    .returning({ id: duenos.id });
if (marcados.length === 0) {
    console.error(`No existe un dueño con el correo ${correo}.`);
    process.exit(1);
}
console.log(`${correo}: ${opcion === "--quitar" ? "ya no es" : "ahora es"} administrador.`);
process.exit(0);
