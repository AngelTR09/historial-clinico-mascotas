ALTER TABLE "owners" ADD COLUMN "cognito_sub" text;--> statement-breakpoint
ALTER TABLE "vets" ADD COLUMN "cognito_sub" text;--> statement-breakpoint
CREATE UNIQUE INDEX "owners_cognito_sub_idx" ON "owners" USING btree ("cognito_sub");--> statement-breakpoint
CREATE UNIQUE INDEX "vets_cognito_sub_idx" ON "vets" USING btree ("cognito_sub");