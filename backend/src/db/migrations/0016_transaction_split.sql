ALTER TABLE "transactions" ADD COLUMN "split_original_amount" numeric(18, 2);--> statement-breakpoint
ALTER TABLE "transactions" ADD COLUMN "split_with" text;