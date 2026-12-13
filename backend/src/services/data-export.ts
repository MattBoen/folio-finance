import { eq } from "drizzle-orm";
import { db } from "../db/client.js";
import {
  users, plaidItems, accounts, transactions, categories, budgets, userSettings,
  vehicles, propertyAssets, scheduledPayments, netWorthSnapshots, subscriptions,
} from "../db/schema.js";

/** Secrets and internal bookkeeping that never leave the server. */
const PRIVATE = new Set([
  "userId", "passwordHash", "appleSub", "accessTokenEnc", "accessTokenIv", "transactionCursor", "itemId",
  "plaidAccountId", "plaidTransactionId", "plaidPendingTransactionId", "plaidItemId",
  "placesBackfilled", "detailsBackfilled", "stripeCustomerId", "stripeSubscriptionId",
]);

export function scrub<T extends Record<string, unknown>>(rows: T[]): Record<string, unknown>[] {
  return rows.map((row) => Object.fromEntries(Object.entries(row).filter(([k]) => !PRIVATE.has(k))));
}

export async function exportUserData(userId: string) {
  const [profile] = await db.select().from(users).where(eq(users.id, userId));
  const names = new Map((await db.select({ id: categories.id, name: categories.name }).from(categories)).map((c) => [c.id, c.name]));
  const named = (rows: Record<string, unknown>[]) =>
    rows.map((r) => ("categoryId" in r ? { ...r, category: names.get(r.categoryId as string) ?? null } : r));

  return {
    exportedAt: new Date().toISOString(),
    account: scrub(profile ? [profile] : [])[0] ?? null,
    connectedBanks: scrub(await db.select().from(plaidItems).where(eq(plaidItems.userId, userId))),
    accounts: scrub(await db.select().from(accounts).where(eq(accounts.userId, userId))),
    transactions: named(scrub(await db.select().from(transactions).where(eq(transactions.userId, userId)))),
    budgets: named(scrub(await db.select().from(budgets).where(eq(budgets.userId, userId)))),
    settings: scrub(await db.select().from(userSettings).where(eq(userSettings.userId, userId))),
    vehicles: scrub(await db.select().from(vehicles).where(eq(vehicles.userId, userId))),
    properties: scrub(await db.select().from(propertyAssets).where(eq(propertyAssets.userId, userId))),
    scheduledPayments: scrub(await db.select().from(scheduledPayments).where(eq(scheduledPayments.userId, userId))),
    netWorthHistory: scrub(await db.select().from(netWorthSnapshots).where(eq(netWorthSnapshots.userId, userId))),
    subscription: scrub(await db.select().from(subscriptions).where(eq(subscriptions.userId, userId))),
  };
}
