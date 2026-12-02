-- Rollback de 0014. Se pierden los vínculos con Cognito: cada cuenta tendrá que volver a vincularse.
DROP INDEX "owners_cognito_sub_idx";
DROP INDEX "vets_cognito_sub_idx";
ALTER TABLE "owners" DROP COLUMN "cognito_sub";
ALTER TABLE "vets" DROP COLUMN "cognito_sub";
