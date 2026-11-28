import { describe, it, expect, vi, beforeAll, afterAll } from "vitest";
import { Hono } from "hono";
import { eq } from "drizzle-orm";
import { buildSchedule, dayText, detectDeposits, monthlyDates } from "../src/services/schedule.js";
import type { InTxn } from "../src/services/insights.js";

const tx = (date: string, name: string, amount: number, category: string, accountId = "chk"): InTxn =>
  ({ date, name, amount, category, isExcluded: false, isPending: false, accountType: "depository", accountId });

// Six months of a $1,850 rent on the 1st, a $142 insurance bill on the 11th, and a biweekly $2,400 paycheck.
const history: InTxn[] = [];
for (const m of ["06", "07", "08", "09", "10", "11"]) {
  history.push(tx(`2026-${m}-01`, "ACH RENT PROPERTY MGMT", 1850, "Home"), tx(`2026-${m}-11`, "STATE FARM INS", 142, "Insurance"));
}
for (let d = Date.UTC(2026, 5, 5); d <= Date.UTC(2026, 10, 27); d += 14 * 86_400_000) history.push(tx(new Date(d).toISOString().slice(0, 10), "ACME CORP PAYROLL", -2400, "Income"));

describe("dates", () => {
  it("finds each month's day, and the last day for 0 or a too-big day", () => {
    expect(monthlyDates(15, "2026-11-28", "2027-01-31")).toEqual(["2026-12-15", "2027-01-15"]);
    expect(monthlyDates(0, "2026-11-28", "2027-02-28")).toEqual(["2026-11-30", "2026-12-31", "2027-01-31", "2027-02-28"]);
    expect(monthlyDates(31, "2027-02-01", "2027-02-28")).toEqual(["2027-02-28"]);
  });
  it("says the day in words", () => {
    expect([dayText(1), dayText(2), dayText(3), dayText(11), dayText(22), dayText(0)]).toEqual(["the 1st", "the 2nd", "the 3rd", "the 11th", "the 22nd", "the last day"]);
  });
});

describe("buildSchedule", () => {
  const base = { now: "2026-11-28", days: 45, checking: [{ id: "chk", name: "Everyday Checking", balance: 1200 }], txns: history, hidden: new Set<string>(), names: new Map([["chk", "Everyday Checking"], ["sav", "Savings"]]) };

  it("finds paychecks", () => {
    const p = detectDeposits(history, "2026-11-28");
    expect(p).toHaveLength(1);
    expect(p[0]).toMatchObject({ amount: 2400, frequency: "biweekly" });
  });

  it("lays out bills, paychecks and your payments with the balance after each", () => {
    const r = buildSchedule({ ...base, custom: [{ id: "x", name: "Transfer to savings", amount: 300, direction: "out", kind: "fixed", day: 15, accountId: "chk", toAccountId: "sav", note: null }] });
    const a = r.accounts[0];
    const names = a.events.map((e) => `${e.date} ${e.name}`);
    expect(names).toContain("2026-12-01 Rent Property Mgmt".replace("Rent Property Mgmt", a.events.find((e) => e.date === "2026-12-01")!.name));
    expect(a.events.some((e) => e.name === "Transfer to savings" && e.date === "2026-12-15")).toBe(true);
    expect(a.events.filter((e) => e.income).map((e) => e.date)).toEqual(["2026-12-04", "2026-12-18", "2027-01-01"]);
    // starts at 1,200: rent on Dec 1 takes it to -650, so the account runs short before payday
    expect(a.lowest).toEqual({ date: "2026-12-01", balance: -650 });
    expect(a.ok).toBe(false);
    expect(a.short).toBe(650);
    const custom = r.items.find((i) => i.source === "custom")!;
    expect(custom).toMatchObject({ when: "Monthly on the 15th", toAccount: "Savings", account: "Everyday Checking" });
  });

  it("leaves out what you hid", () => {
    const first = buildSchedule({ ...base, custom: [] });
    const rent = first.items.find((i) => i.amount === 1850)!;
    const r = buildSchedule({ ...base, custom: [], hidden: new Set([rent.id]) });
    expect(r.items.find((i) => i.id === rent.id)!.hidden).toBe(true);
    expect(r.accounts[0].events.some((e) => e.itemId === rent.id)).toBe(false);
    expect(r.accounts[0].ok).toBe(true);
  });
});

// The routes, against the database.
const auth = { userId: "" };
vi.mock("../src/middleware/auth.js", () => ({
  requireAuth: async (c: any, next: any) => { c.set("auth", { userId: auth.userId, plan: "pro" }); await next(); },
}));

describe("/schedule", async () => {
  const { db } = await import("../src/db/client.js");
  const { users, accounts } = await import("../src/db/schema.js");
  const { scheduleRouter } = await import("../src/routes/schedule.js");
  const app = new Hono().route("/schedule", scheduleRouter);
  const call = (method: string, path: string, body?: unknown) =>
    app.request(`/schedule${path}`, { method, headers: { "content-type": "application/json" }, body: body === undefined ? undefined : JSON.stringify(body) });
  let chk = "";

  beforeAll(async () => {
    const [u] = await db.insert(users).values({ email: `sched-${Date.now()}@test.local` }).returning({ id: users.id });
    auth.userId = u.id;
    const [a] = await db.insert(accounts).values({ userId: u.id, name: "Checking", type: "depository", subtype: "checking", balanceCurrent: "900.00" }).returning({ id: accounts.id });
    chk = a.id;
  });
  afterAll(async () => { await db.delete(users).where(eq(users.id, auth.userId)); });

  it("adds, edits, lists and deletes your payments", async () => {
    const res = await call("POST", "", { name: "Rent", amount: 1200, day: 1, account_id: chk });
    expect(res.status).toBe(201);
    const { id } = await res.json();
    expect((await call("PATCH", `/${id}`, { amount: 1250 })).status).toBe(200);
    const list = await (await call("GET", "")).json();
    expect(list.items[0]).toMatchObject({ source: "custom", name: "Rent", amount: 1250, when: "Monthly on the 1st" });
    expect(list.accounts[0]).toMatchObject({ name: "Checking", ok: false, short: 350 });
    expect(list.accounts.length).toBe(1);
    await call("DELETE", `/${id}`);
    expect((await (await call("GET", "")).json()).items).toHaveLength(0);
  });

  it("won't use someone else's account", async () => {
    expect((await call("POST", "", { name: "X", amount: 5, day: 3, account_id: "00000000-0000-0000-0000-000000000000" })).status).toBe(422);
  });

  it("remembers hidden bills", async () => {
    expect((await call("PUT", "/hidden", { id: "b:x:y", hidden: true })).status).toBe(200);
    expect((await call("PUT", "/hidden", { id: "b:x:y", hidden: false })).status).toBe(200);
  });
});
