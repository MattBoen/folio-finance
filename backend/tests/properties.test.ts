import { describe, it, expect, vi, beforeAll, afterAll } from "vitest";
import { Hono } from "hono";
import { eq } from "drizzle-orm";

const auth = { userId: "" };
vi.mock("../src/middleware/auth.js", () => ({
  requireAuth: async (c: any, next: any) => { c.set("auth", { userId: auth.userId, plan: "pro" }); await next(); },
}));

const { db } = await import("../src/db/client.js");
const { users, accounts, homePriceIndex } = await import("../src/db/schema.js");
const P = await import("../src/services/properties.js");
const { propertiesRouter } = await import("../src/routes/properties.js");
const app = new Hono().route("/properties", propertiesRouter);
const call = (method: string, path: string, body?: unknown) =>
  app.request(`/properties${path}`, { method, headers: { "content-type": "application/json" }, body: body === undefined ? undefined : JSON.stringify(body) });

describe("mortgage math", () => {
  const loan = { mode: "manual" as const, balance: 250_000, asOf: "2026-02-10", rate: 6.5, payment: 1580.17, escrow: 420, day: 1 };
  it("splits a payment into interest and principal", () => {
    expect(P.splitPayment(250_000, loan)).toEqual({ interest: 1354.17, principal: 226 });
  });
  it("pays the statement balance down on each due date since", () => {
    expect(P.amortizedBalance(loan, "2026-02-28")).toBe(250_000); // nothing due yet
    expect(P.amortizedBalance(loan, "2026-03-01")).toBe(249_774);
    expect(P.amortizedBalance(loan, "2026-11-28")).toBeCloseTo(247_921.34, 2); // 9 payments, Mar–Nov
  });
  it("works out equity, ratios, the next payment and the payoff", () => {
    const s = P.homeSummary(325_000, loan, 247_921.34, "2026-11-28");
    expect(s.equity).toBeCloseTo(77_078.66, 2);
    expect(s.ltv).toBeCloseTo(0.7628, 4);
    expect(s.debtToEquity).toBeCloseTo(3.22, 2);
    expect(s.next).toMatchObject({ date: "2026-12-01", principal: 237.26, interest: 1342.91, escrow: 420, total: 2000.17 });
    expect(s.ytd).toMatchObject({ principal: 2078.66, since: "2026-02-10" });
    expect(s.payoff).toBe("2056-02-01");
  });
  it("a 30-year loan costs the textbook interest", () => {
    const s = P.homeSummary(300_000, { ...loan, asOf: "2026-11-28" }, 250_000, "2026-11-28");
    expect(s.monthsLeft).toBe(360);
    expect(s.interestLeft).toBeCloseTo(318_861.58, 0);
  });
  it("no mortgage means all of it is equity", () => {
    expect(P.homeSummary(200_000, null, 0, "2026-11-28")).toMatchObject({ equity: 200_000, ltv: 0, mortgage: false });
  });
  it("clamps due days to short months", () => {
    expect(P.addMonths("2026-01-31", 1, 31)).toBe("2026-02-28");
    expect(P.firstDueAfter("2026-11-28", 1)).toBe("2026-12-01");
    expect(P.firstDueAfter("2026-11-28", 28)).toBe("2026-12-28");
  });
});

describe("FHFA sheet", () => {
  it("reads ZIP area, year, quarter and index, skipping headers", () => {
    const xml = `<sheetData><row r="5"><c r="A5" t="s"><v>3</v></c><c r="B5" t="s"><v>0</v></c></row>
      <row r="6"><c r="A6" s="8"><v>587</v></c><c r="B6"><v>2026</v></c><c r="C6"><v>3</v></c><c r="D6"><v>343.76</v></c><c r="E6" t="s"><v>8</v></c></row>
      <row r="7"><c r="A7"><v>10</v></c><c r="B7"><v>1995</v></c><c r="C7"><v>1</v></c><c r="D7"><v>100</v></c></row></sheetData>`;
    expect(P.parseHpiSheet(xml)).toEqual([{ zip3: "587", year: 2026, quarter: 3, value: 343.76 }, { zip3: "010", year: 1995, quarter: 1, value: 100 }]);
  });
});

describe("/properties", () => {
  beforeAll(async () => {
    const [u] = await db.insert(users).values({ email: `prop-${Date.now()}@test.local` }).returning({ id: users.id });
    auth.userId = u.id;
    await db.insert(homePriceIndex).values([
      { zip3: "000", year: 2021, quarter: 2, value: "200.00" },
      { zip3: "000", year: 2026, quarter: 2, value: "260.00" },
    ]).onConflictDoNothing();
  });
  afterAll(async () => {
    await db.delete(users).where(eq(users.id, auth.userId));
    await db.delete(homePriceIndex).where(eq(homePriceIndex.zip3, "000"));
  });

  let homeId = "";
  it("adds a home from what you paid and when, moved by the ZIP area's price index", async () => {
    const res = await call("POST", "", { kind: "home", details: { zip: "00001", beds: 3, baths: 2, sqft: 1850, type: "house" }, purchase_price: 280_000, purchase_date: "2021-06" });
    expect(res.status).toBe(201);
    const { property } = await res.json();
    homeId = property.accountId;
    expect(property.value).toBe(364_000); // 280,000 x 260/200
    expect(property.index).toEqual({ latest: "2026 Q2", change: 0.3 });
    expect(property.home).toMatchObject({ equity: 364_000, mortgage: false });
  });
  it("asks for a ZIP for homes", async () => {
    expect((await call("POST", "", { kind: "home", value: 100_000 })).status).toBe(422);
  });
  it("adds a mortgage from the statement and makes a Mortgage account", async () => {
    const res = await call("PUT", `/${homeId}/mortgage`, { mode: "manual", balance: 250_000, rate: 6.5, payment: 1580.17, escrow: 420, day: 1, lender: "Gate City Bank" });
    expect(res.status).toBe(200);
    const { property } = await res.json();
    expect(property.home).toMatchObject({ mortgage: true, balance: 250_000, equity: 114_000, mode: "manual" });
    const [m] = await db.select().from(accounts).where(eq(accounts.id, property.home.accountId));
    expect(m).toMatchObject({ type: "loan", subtype: "mortgage", balanceCurrent: "250000.00" });
    // the mortgage account leads back to the home
    expect((await (await call("GET", `/${property.home.accountId}`)).json()).property.accountId).toBe(homeId);
  });
  it("your own value with automatic updates off stays put", async () => {
    const { property } = await (await call("PATCH", `/${homeId}`, { value: 350_000, auto: false })).json();
    expect(property).toMatchObject({ value: 350_000, autoValue: false, valueSource: "manual" });
  });
  it("turning automatic updates back on moves it from your value", async () => {
    const { property } = await (await call("PATCH", `/${homeId}`, { auto: true })).json();
    expect(property.value).toBe(350_000); // set today, so no index movement yet
    expect(property.autoValue).toBe(true);
  });
  it("adds a watch with just a value", async () => {
    const res = await call("POST", "", { kind: "watch", details: { brand: "Longines", model: "Conquest", year: 2024 }, value: 1450 });
    const { property } = await res.json();
    expect(property).toMatchObject({ name: "2024 Longines Conquest", value: 1450, autoValue: false, home: null });
  });
  it("lists everything", async () => {
    const { properties } = await (await call("GET", "")).json();
    expect(properties.map((p: any) => p.kind).sort()).toEqual(["home", "watch"]);
  });
  it("removing the mortgage deletes the account Folio made", async () => {
    const before = (await (await call("GET", `/${homeId}`)).json()).property.home.accountId;
    const { property } = await (await call("PUT", `/${homeId}/mortgage`, { mode: "none", paid_off: true })).json();
    expect(property.home).toMatchObject({ mortgage: false, paidOff: true });
    const [m] = await db.select().from(accounts).where(eq(accounts.id, before));
    expect(m.deletedAt).not.toBeNull();
  });
});
