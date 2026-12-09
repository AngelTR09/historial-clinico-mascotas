-- Rollback de 0016. Se pierde quién era el administrador general: sigue siendo administrador común.
DROP INDEX "owners_admin_general_unico_idx";
ALTER TABLE "owners" DROP CONSTRAINT "owners_general_es_admin_chk";
ALTER TABLE "owners" DROP COLUMN "is_super_admin";
