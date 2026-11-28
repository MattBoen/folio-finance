import { Hono } from "hono";
import { zValidator } from "@hono/zod-validator";
import { z } from "zod";
import { and, eq, isNull } from "drizzle-orm";
import { db } from "../db/client.js";
import { accounts, scheduledPayments, userSettings } from "../db/schema.js";
import { requireAuth } from "../middleware/auth.js";
import { loadInsightInputs } from "../services/insight-data.js";
import { buildSchedule } from "../services/schedule.js";
import { isoDay } from "../services/properties.js";

const router = new Hono();

const SAVINGS = /sav|cd|money market/i;

// What's coming out of (and into) each checking account over the next weeks, and the balance after each.
router.get("/", requireAuth, zValidator("query", z.object({ days: z.coerce.number().int().min(7).max(90).default(45) })), async (c) => {
  const { userId } = c.get("auth");
  const now = isoDay(new Date()), { days } = c.req.valid("query");
  const accts = await db.select({ id: accounts.id, name: accounts.name, type: accounts.type, subtype: accounts.subtype, balance: accounts.balanceCurrent, hidden: accounts.isHidden })
    .from(accounts).where(and(eq(accounts.userId, userId), isNull(accounts.deletedAt)));
  const checking = accts.filter((a) => a.type === "depository" && !a.hidden && !SAVINGS.test(a.subtype ?? "")).map((a) => ({ id: a.id, name: a.name, balance: Number(a.balance ?? 0) }));
  const { txns } = await loadInsightInputs(userId, now, 200);
  const custom = (await db.select().from(scheduledPayments).where(eq(scheduledPayments.userId, userId)))
    .map((p) => ({ ...p, amount: Number(p.amount) }));
  const [s] = await db.select({ hidden: userSettings.scheduleHidden }).from(userSettings).where(eq(userSettings.userId, userId));
  return c.json({
    ...buildSchedule({ now, days, checking, txns, custom, hidden: new Set(s?.hidden ?? []), names: new Map(accts.map((a) => [a.id, a.name])) }),
    // Accounts a payment can come from or go to, for the editor.
    choices: accts.filter((a) => !a.hidden && ["depository", "credit", "loan"].includes(a.type)).map((a) => ({ id: a.id, name: a.name, type: a.type, subtype: a.subtype })),
  });
});

const payment = z.object({
  name: z.string().trim().min(1).max(80),
  amount: z.number().positive().max(10_000_000),
  direction: z.enum(["out", "in"]).default("out"),
  kind: z.enum(["fixed", "variable"]).default("fixed"),
  day: z.number().int().min(0).max(31),
  account_id: z.string().uuid().nullish(),
  to_account_id: z.string().uuid().nullish(),
  note: z.string().trim().max(200).nullish(),
});

async function ownsAccounts(userId: string, ids: (string | null | undefined)[]) {
  for (const id of ids) {
    if (!id) continue;
    const [a] = await db.select({ id: accounts.id }).from(accounts).where(and(eq(accounts.id, id), eq(accounts.userId, userId), isNull(accounts.deletedAt)));
    if (!a) return false;
  }
  return true;
}

router.post("/", requireAuth, zValidator("json", payment), async (c) => {
  const { userId } = c.get("auth");
  const b = c.req.valid("json");
  if (!(await ownsAccounts(userId, [b.account_id, b.to_account_id]))) return c.json({ error: "Pick one of your accounts" }, 422);
  const [row] = await db.insert(scheduledPayments).values({
    userId, name: b.name, amount: b.amount.toFixed(2), direction: b.direction, kind: b.kind, day: b.day,
    accountId: b.account_id ?? null, toAccountId: b.to_account_id ?? null, note: b.note || null,
  }).returning({ id: scheduledPayments.id });
  return c.json({ id: row.id }, 201);
});

router.patch("/:id", requireAuth, zValidator("json", payment.partial()), async (c) => {
  const { userId } = c.get("auth");
  const b = c.req.valid("json");
  if (!(await ownsAccounts(userId, [b.account_id, b.to_account_id]))) return c.json({ error: "Pick one of your accounts" }, 422);
  const set: Partial<typeof scheduledPayments.$inferInsert> = {};
  if (b.name !== undefined) set.name = b.name;
  if (b.amount !== undefined) set.amount = b.amount.toFixed(2);
  if (b.direction !== undefined) set.direction = b.direction;
  if (b.kind !== undefined) set.kind = b.kind;
  if (b.day !== undefined) set.day = b.day;
  if (b.account_id !== undefined) set.accountId = b.account_id ?? null;
  if (b.to_account_id !== undefined) set.toAccountId = b.to_account_id ?? null;
  if (b.note !== undefined) set.note = b.note || null;
  const r = await db.update(scheduledPayments).set(set).where(and(eq(scheduledPayments.id, c.req.param("id")), eq(scheduledPayments.userId, userId))).returning({ id: scheduledPayments.id });
  if (!r.length) return c.json({ error: "Not found" }, 404);
  return c.json({ ok: true });
});

router.delete("/:id", requireAuth, async (c) => {
  const { userId } = c.get("auth");
  await db.delete(scheduledPayments).where(and(eq(scheduledPayments.id, c.req.param("id")), eq(scheduledPayments.userId, userId)));
  return c.json({ ok: true });
});

// Hide (or show again) a bill or paycheck Folio found.
router.put("/hidden", requireAuth, zValidator("json", z.object({ id: z.string().min(3).max(300), hidden: z.boolean() })), async (c) => {
  const { userId } = c.get("auth");
  const { id, hidden } = c.req.valid("json");
  const [s] = await db.select({ hidden: userSettings.scheduleHidden }).from(userSettings).where(eq(userSettings.userId, userId));
  const set = new Set(s?.hidden ?? []);
  if (hidden) set.add(id); else set.delete(id);
  await db.insert(userSettings).values({ userId, scheduleHidden: [...set] })
    .onConflictDoUpdate({ target: userSettings.userId, set: { scheduleHidden: [...set] } });
  return c.json({ ok: true });
});

export { router as scheduleRouter };
