CREATE TABLE "home_price_index" (
	"zip3" text NOT NULL,
	"year" integer NOT NULL,
	"quarter" integer NOT NULL,
	"value" numeric(12, 2) NOT NULL,
	CONSTRAINT "home_price_index_zip3_year_quarter_pk" PRIMARY KEY("zip3","year","quarter")
);
--> statement-breakpoint
CREATE TABLE "property_assets" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"user_id" uuid NOT NULL,
	"account_id" uuid NOT NULL,
	"kind" text NOT NULL,
	"details" jsonb DEFAULT '{}'::jsonb NOT NULL,
	"base_value" numeric(18, 2) NOT NULL,
	"base_date" date NOT NULL,
	"auto_value" boolean DEFAULT true NOT NULL,
	"value_source" text DEFAULT 'manual' NOT NULL,
	"valued_at" timestamp with time zone DEFAULT now() NOT NULL,
	"purchase_price" numeric(18, 2),
	"purchase_date" date,
	"loan" jsonb,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL
);
--> statement-breakpoint
ALTER TABLE "property_assets" ADD CONSTRAINT "property_assets_user_id_users_id_fk" FOREIGN KEY ("user_id") REFERENCES "public"."users"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "property_assets" ADD CONSTRAINT "property_assets_account_id_accounts_id_fk" FOREIGN KEY ("account_id") REFERENCES "public"."accounts"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
CREATE INDEX "property_assets_user_idx" ON "property_assets" USING btree ("user_id");--> statement-breakpoint
CREATE UNIQUE INDEX "property_assets_account_idx" ON "property_assets" USING btree ("account_id");