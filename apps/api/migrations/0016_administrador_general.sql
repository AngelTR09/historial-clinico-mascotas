ALTER TABLE "owners" ADD COLUMN "is_super_admin" boolean DEFAULT false NOT NULL;--> statement-breakpoint
CREATE UNIQUE INDEX "owners_admin_general_unico_idx" ON "owners" USING btree ("is_super_admin") WHERE "owners"."is_super_admin";--> statement-breakpoint
ALTER TABLE "owners" ADD CONSTRAINT "owners_general_es_admin_chk" CHECK ("owners"."is_super_admin" = false OR "owners"."is_admin" = true);