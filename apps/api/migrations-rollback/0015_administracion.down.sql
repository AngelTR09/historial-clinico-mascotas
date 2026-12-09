-- Rollback de 0015. Se pierde quién era administrador y qué cuentas estaban suspendidas: las suspendidas vuelven a funcionar.
ALTER TABLE "owners" DROP COLUMN "is_admin";
ALTER TABLE "owners" DROP COLUMN "suspended_at";
