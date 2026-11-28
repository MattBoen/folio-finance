import { Hono } from "hono";
import { zValidator } from "@hono/zod-validator";
import { z } from "zod";
import { and, eq, isNull, or, sql } from "drizzle-orm";
import { db } from "../db/client.js";
import { accounts, propertyAssets } from "../db/schema.js";
import { requireAuth } from "../middleware/auth.js";
import { takeNetWorthSnapshot } from "../services/plaid-sync.js";
import { homeSummary, indexedValue, isoDay, loanBalanceNow, refreshProperties, type Loan } from "../services/properties.js";
import { loadAccount } from "./accounts.js";

const router = new Hono();

// Never log addresses or request bodies from this router.

const str = (max: number) => z.string().trim().max(max).optional();
const details = z.object({
  // home
  type: str(40), zip: z.string().trim().regex(/^\d{5}$/, "ZIP is 5 digits").optional(), city: str(80), beds: z.number().min(0).max(50).optional(),
  baths: z.number().min(0).max(50).optional(), sqft: z.number().int().min(0).max(100_000).optional(), lot: str(40), year_built: z.number().int().min(1700).max(2100).optional(),
  condition: str(30), hoa: z.number().min(0).max(100_000).optional(), updates: str(400),
  // watch / item
  brand: str(60), model: str(80), year: z.number().int().min(1800).max(2100).optional(), notes: str(400),
}).strict();
const isoDate = z.string().regex(/^\d{4}-\d{2}(-\d{2})?$/).transform((s) => (s.length === 7 ? `${s}-01` : s));

const SUBTYPE = { home: "home", watch: "watch", item: "item" } as const;
const autoName = (kind: string, d: z.infer<typeof details>) =>
  kind === "home"
    ? [d.beds != null && `${d.beds} bd`, d.baths != null && `${d.baths} ba`, d.type || "home", d.city].filter(Boolean).join(" ") || "Home"
    : [d.year, d.brand, d.model].filter(Boolean).join(" ") || (kind === "watch" ? "Watch" : "Item");

async function loadProperty(userId: string, accountId: string) {
  const [row] = await db.select({ p: propertyAssets, name: accounts.name, balance: accounts.balanceCurrent }).from(propertyAssets)
    .innerJoin(accounts, eq(propertyAssets.accountId, accounts.id))
    .where(and(eq(propertyAssets.userId, userId), isNull(accounts.deletedAt),
      or(eq(propertyAssets.accountId, accountId), sql`${propertyAssets.loan}->>'accountId' = ${accountId}`)));
  return row;
}

async function present(userId: string, row: NonNullable<Awaited<ReturnType<typeof loadProperty>>>, now = new Date()) {
  const { p } = row, today = isoDay(now), value = Number(row.balance ?? 0), loan = p.loan as Loan | null;
  const idx = p.kind === "home" ? await indexedValue(p) : null;
  const balance = loan ? await loanBalanceNow(userId, loan, today) : 0;
  const d = (p.details ?? {}) as Record<string, unknown>;
  return {
    accountId: p.accountId, kind: p.kind, name: row.name, details: d, value,
    autoValue: p.autoValue, valueSource: p.valueSource, valuedAt: p.valuedAt, baseValue: Number(p.baseValue), baseDate: p.baseDate,
    purchasePrice: p.purchasePrice == null ? null : Number(p.purchasePrice), purchaseDate: p.purchaseDate,
    // Price index for the home's ZIP area: the newest quarter and the change since the value it started from.
    index: idx?.latest ? { latest: idx.latest, change: Math.round((idx.ratio - 1) * 10_000) / 10_000 } : null,
    home: p.kind === "home" ? homeSummary(value, loan, balance, today, !!d.paid_off) : null,
  };
}

// Every home, watch and item, with equity and mortgage for homes.
router.get("/", requireAuth, async (c) => {
  const { userId } = c.get("auth");
  if (await refreshProperties(userId).catch(() => false)) await takeNetWorthSnapshot(userId);
  const rows = await db.select({ p: propertyAssets, name: accounts.name, balance: accounts.balanceCurrent }).from(propertyAssets)
    .innerJoin(accounts, eq(propertyAssets.accountId, accounts.id))
    .where(and(eq(propertyAssets.userId, userId), isNull(accounts.deletedAt)));
  return c.json({ properties: await Promise.all(rows.map((r) => present(userId, r))) });
});

// One by its account id (or its mortgage's account id).
router.get("/:accountId", requireAuth, async (c) => {
  const { userId } = c.get("auth");
  const row = await loadProperty(userId, c.req.param("accountId"));
  if (!row) return c.json({ error: "Not found" }, 404);
  return c.json({ property: await present(userId, row) });
});

router.post(
  "/",
  requireAuth,
  zValidator("json", z.object({
    kind: z.enum(["home", "watch", "item"]),
    name: z.string().trim().max(80).optional(),
    details: details.default({}),
    value: z.number().min(0).max(1_000_000_000).optional(),
    purchase_price: z.number().min(0).max(1_000_000_000).optional(),
    purchase_date: isoDate.optional(),
  })),
  async (c) => {
    const { userId } = c.get("auth");
    const b = c.req.valid("json"), now = new Date(), today = isoDay(now);
    if (b.kind === "home" && !b.details.zip) return c.json({ error: "Add the home's ZIP code so Folio can follow prices there." }, 422);
    // A home with only what you paid and when: start from that, and the price index brings it to today.
    const fromPurchase = b.value == null && b.purchase_price != null && b.purchase_date != null && b.purchase_date <= today;
    if (b.value == null && !fromPurchase) return c.json({ error: "Enter today's value, or what you paid and when." }, 422);
    const baseValue = fromPurchase ? b.purchase_price! : b.value!, baseDate = fromPurchase ? b.purchase_date! : today;
    const start = await indexedValue({ kind: b.kind, details: b.details, baseValue: String(baseValue), baseDate });
    const [acct] = await db.insert(accounts).values({
      userId, name: b.name?.trim() || autoName(b.kind, b.details), type: "other", subtype: SUBTYPE[b.kind],
      balanceCurrent: start.value.toFixed(2), officialName: b.kind === "home" ? "Home value estimate" : "Your value",
    }).returning({ id: accounts.id });
    await db.insert(propertyAssets).values({
      userId, accountId: acct.id, kind: b.kind, details: b.details, baseValue: baseValue.toFixed(2), baseDate,
      autoValue: b.kind === "home", valueSource: fromPurchase && start.ratio !== 1 ? "index" : "manual",
      purchasePrice: b.purchase_price?.toFixed(2) ?? null, purchaseDate: b.purchase_date ?? null,
    });
    await takeNetWorthSnapshot(userId);
    const row = await loadProperty(userId, acct.id);
    return c.json({ property: await present(userId, row!), account: await loadAccount(userId, acct.id) }, 201);
  }
);

// Change details, set your own value (kept or not), or turn automatic updates back on.
router.patch(
  "/:accountId",
  requireAuth,
  zValidator("json", z.object({
    name: z.string().trim().min(1).max(80).optional(),
    details: details.partial().optional(),
    value: z.number().min(0).max(1_000_000_000).optional(),
    auto: z.boolean().optional(), // homes: follow the price index (true) or keep your value (false)
    purchase_price: z.number().min(0).max(1_000_000_000).nullish(),
    purchase_date: isoDate.nullish(),
  })),
  async (c) => {
    const { userId } = c.get("auth");
    const b = c.req.valid("json"), now = new Date(), today = isoDay(now);
    const row = await loadProperty(userId, c.req.param("accountId"));
    if (!row || row.p.accountId !== c.req.param("accountId")) return c.json({ error: "Not found" }, 404);
    const { p } = row;
    const set: Partial<typeof propertyAssets.$inferInsert> = {};
    if (b.details) set.details = { ...(p.details as object), ...b.details };
    if (b.purchase_price !== undefined) set.purchasePrice = b.purchase_price == null ? null : b.purchase_price.toFixed(2);
    if (b.purchase_date !== undefined) set.purchaseDate = b.purchase_date ?? null;
    // Your number becomes the new starting point; with automatic updates on, the price index moves it from today.
    if (b.value !== undefined) Object.assign(set, { baseValue: b.value.toFixed(2), baseDate: today, valueSource: "manual", valuedAt: now });
    if (b.auto !== undefined && p.kind === "home") set.autoValue = b.auto;
    if (Object.keys(set).length) await db.update(propertyAssets).set(set).where(eq(propertyAssets.id, p.id));
    const next = { ...p, ...set } as typeof p;
    const value = b.value !== undefined && !(next.kind === "home" && next.autoValue) ? b.value
      : next.kind === "home" && next.autoValue ? (await indexedValue(next)).value : undefined;
    await db.update(accounts).set({ ...(b.name ? { name: b.name } : {}), ...(value !== undefined ? { balanceCurrent: value.toFixed(2) } : {}), updatedAt: now })
      .where(and(eq(accounts.id, p.accountId), eq(accounts.userId, userId)));
    await takeNetWorthSnapshot(userId);
    return c.json({ property: await present(userId, (await loadProperty(userId, p.accountId))!) });
  }
);

// The mortgage: typed from the statement (Folio makes a Mortgage account and pays it down each month), a linked bank loan, or none.
router.put(
  "/:accountId/mortgage",
  requireAuth,
  zValidator("json", z.discriminatedUnion("mode", [
    z.object({ mode: z.literal("none"), paid_off: z.boolean().optional() }),
    z.object({
      mode: z.literal("manual"), balance: z.number().positive().max(1_000_000_000), rate: z.number().min(0).max(25), payment: z.number().positive().max(10_000_000),
      escrow: z.number().min(0).max(1_000_000).optional(), day: z.number().int().min(1).max(28).default(1), lender: z.string().trim().max(60).optional(),
    }),
    z.object({
      mode: z.literal("linked"), account_id: z.string().uuid(), rate: z.number().min(0).max(25), payment: z.number().positive().max(10_000_000),
      escrow: z.number().min(0).max(1_000_000).optional(), day: z.number().int().min(1).max(28).default(1),
    }),
  ])),
  async (c) => {
    const { userId } = c.get("auth");
    const b = c.req.valid("json"), now = new Date(), today = isoDay(now);
    const row = await loadProperty(userId, c.req.param("accountId"));
    if (!row || row.p.kind !== "home" || row.p.accountId !== c.req.param("accountId")) return c.json({ error: "Not found" }, 404);
    const old = row.p.loan as Loan | null;
    const dropOwned = async () => {
      if (old?.owned && old.accountId)
        await db.update(accounts).set({ deletedAt: now, updatedAt: now }).where(and(eq(accounts.id, old.accountId), eq(accounts.userId, userId)));
    };
    let loan: Loan | null = null;
    const det = { ...(row.p.details as Record<string, unknown>) };
    delete det.paid_off;
    if (b.mode === "none") {
      await dropOwned();
      if (b.paid_off) det.paid_off = true;
    } else if (b.mode === "linked") {
      const [l] = await db.select({ id: accounts.id }).from(accounts)
        .where(and(eq(accounts.id, b.account_id), eq(accounts.userId, userId), eq(accounts.type, "loan"), isNull(accounts.deletedAt)));
      if (!l) return c.json({ error: "Pick one of your loan accounts" }, 422);
      await dropOwned();
      loan = { mode: "linked", accountId: l.id, rate: b.rate, payment: b.payment, escrow: b.escrow ?? 0, day: b.day };
    } else {
      let accountId = old?.owned ? old.accountId : undefined;
      const name = `${row.name} mortgage`;
      const [still] = accountId ? await db.select({ id: accounts.id }).from(accounts).where(and(eq(accounts.id, accountId), isNull(accounts.deletedAt))) : [];
      if (still) await db.update(accounts).set({ name, balanceCurrent: b.balance.toFixed(2), ...(b.lender ? { officialName: b.lender } : {}), updatedAt: now }).where(eq(accounts.id, still.id));
      else {
        const [m] = await db.insert(accounts).values({ userId, name, type: "loan", subtype: "mortgage", balanceCurrent: b.balance.toFixed(2), officialName: b.lender || "Mortgage" })
          .returning({ id: accounts.id });
        accountId = m.id;
      }
      loan = { mode: "manual", balance: b.balance, asOf: today, rate: b.rate, payment: b.payment, escrow: b.escrow ?? 0, day: b.day, accountId, owned: true, lender: b.lender ?? null };
    }
    await db.update(propertyAssets).set({ loan, details: det }).where(eq(propertyAssets.id, row.p.id));
    await takeNetWorthSnapshot(userId);
    return c.json({ property: await present(userId, (await loadProperty(userId, row.p.accountId))!) });
  }
);

export { router as propertiesRouter };
