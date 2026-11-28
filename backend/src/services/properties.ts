// Homes, watches and other things you own: their value, the FHFA price index that moves a home's value,
// and the mortgage (from the monthly statement, or a linked bank loan).
import { inflateRawSync } from "node:zlib";
import { and, eq, isNull, sql } from "drizzle-orm";
import { db } from "../db/client.js";
import { accounts, homePriceIndex, propertyAssets } from "../db/schema.js";

// ── Mortgage math ─────────────────────────────────────────────────────────────

export type Loan = {
  mode: "manual" | "linked";
  balance?: number; // what you owed on `asOf` (manual only)
  asOf?: string; // YYYY-MM-DD
  rate: number; // annual %, e.g. 6.25
  payment: number; // monthly principal + interest
  escrow?: number; // monthly taxes + insurance
  day: number; // due day of the month, 1-28
  accountId?: string; // the Mortgage account (made by Folio when manual, or the linked bank loan)
  owned?: boolean; // true when Folio made the Mortgage account
  lender?: string | null;
};

const r2 = (n: number) => Math.round(n * 100) / 100;
export const isoDay = (d: Date) => d.toISOString().slice(0, 10);

/** The `day` of the month `n` months after the month of `iso` (clamped to that month's length). */
export function addMonths(iso: string, n: number, day: number): string {
  const [y, m] = iso.split("-").map(Number);
  const t = new Date(Date.UTC(y, m - 1 + n, 1));
  const last = new Date(Date.UTC(t.getUTCFullYear(), t.getUTCMonth() + 1, 0)).getUTCDate();
  return `${t.getUTCFullYear()}-${String(t.getUTCMonth() + 1).padStart(2, "0")}-${String(Math.min(day, last)).padStart(2, "0")}`;
}
/** The first due date strictly after `iso`. */
export function firstDueAfter(iso: string, day: number): string {
  const d = addMonths(iso, 0, day);
  return d > iso ? d : addMonths(iso, 1, day);
}
/** How one payment splits at this balance. */
export function splitPayment(balance: number, loan: Pick<Loan, "rate" | "payment">) {
  const interest = r2((balance * (loan.rate || 0)) / 1200);
  const principal = r2(Math.max(0, Math.min(balance, (loan.payment || 0) - interest)));
  return { interest, principal };
}
/** A typed-in loan: the statement balance, paid down by each payment that has come due since. */
export function amortizedBalance(loan: Loan, today: string): number {
  let bal = loan.balance ?? 0;
  let d = firstDueAfter(loan.asOf ?? today, loan.day || 1);
  for (let i = 0; d <= today && bal > 0 && i < 720; i++, d = addMonths(d, 1, loan.day || 1)) bal = r2(bal - splitPayment(bal, loan).principal);
  return bal;
}

export type HomeSummary = {
  value: number; balance: number; equity: number; ltv: number | null; debtToEquity: number | null; mortgage: boolean; paidOff: boolean;
  mode?: "manual" | "linked"; accountId?: string | null; rate?: number; payment?: number; escrow?: number; day?: number; asOf?: string | null; lender?: string | null;
  next?: { date: string; principal: number; interest: number; escrow: number; total: number };
  payoff?: string | null; monthsLeft?: number | null; interestLeft?: number | null;
  ytd?: { principal: number; interest: number; since: string | null } | null;
};

/** Equity, loan-to-value, debt-to-equity, the next payment's split, this year's split, and the payoff date. `balance` is today's loan balance. */
export function homeSummary(value: number, loan: Loan | null, balance: number, today: string, paidOff = false): HomeSummary {
  if (!loan) return { value, balance: 0, equity: value, ltv: value ? 0 : null, debtToEquity: 0, mortgage: false, paidOff };
  const day = loan.day || 1, equity = r2(value - balance), escrow = loan.escrow || 0;
  const next = firstDueAfter(today, day), sp = splitPayment(balance, loan);
  let bal = balance, interestLeft = 0, months = 0, d = next;
  while (bal > 0.5 && months < 720 && loan.payment > splitPayment(bal, loan).interest) {
    const x = splitPayment(bal, loan); interestLeft += x.interest; bal -= x.principal; months++;
    if (bal > 0.5) d = addMonths(d, 1, day);
  }
  let ytd: HomeSummary["ytd"] = null;
  if (loan.mode === "manual" && loan.asOf) {
    const y0 = today.slice(0, 4) + "-01-01";
    let b = loan.balance ?? 0, dd = firstDueAfter(loan.asOf, day), p = 0, i = 0;
    for (let k = 0; dd <= today && b > 0 && k < 720; k++, dd = addMonths(dd, 1, day)) {
      const x = splitPayment(b, loan); if (dd >= y0) { p += x.principal; i += x.interest; } b -= x.principal;
    }
    if (p + i > 0) ytd = { principal: r2(p), interest: r2(i), since: loan.asOf > y0 ? loan.asOf : null };
  }
  const done = bal <= 0.5;
  return {
    value, balance: r2(balance), equity, ltv: value ? r2((balance / value) * 100) / 100 : null, debtToEquity: equity > 0 ? r2(balance / equity) : null,
    mortgage: true, paidOff: false, mode: loan.mode, accountId: loan.accountId ?? null, rate: loan.rate, payment: loan.payment, escrow, day,
    asOf: loan.asOf ?? null, lender: loan.lender ?? null,
    next: { date: next, principal: sp.principal, interest: sp.interest, escrow, total: r2(loan.payment + escrow) },
    payoff: done ? d : null, monthsLeft: done ? months : null, interestLeft: done ? r2(interestLeft) : null, ytd,
  };
}

// ── FHFA home price index (3-digit ZIP, quarterly) ────────────────────────────

const FHFA_URL = "https://www.fhfa.gov/hpi/download/quarterly_datasets/hpi_at_3zip.xlsx";

/** Reads one file out of a .zip (an .xlsx is a zip) without extra dependencies. */
export function unzipEntry(buf: Buffer, name: string): Buffer | null {
  let eocd = -1;
  for (let i = buf.length - 22; i >= Math.max(0, buf.length - 65_557); i--) if (buf.readUInt32LE(i) === 0x06054b50) { eocd = i; break; }
  if (eocd < 0) return null;
  const count = buf.readUInt16LE(eocd + 10);
  let p = buf.readUInt32LE(eocd + 16);
  for (let i = 0; i < count; i++) {
    if (buf.readUInt32LE(p) !== 0x02014b50) return null;
    const method = buf.readUInt16LE(p + 10), csize = buf.readUInt32LE(p + 20), nlen = buf.readUInt16LE(p + 28), elen = buf.readUInt16LE(p + 30), clen = buf.readUInt16LE(p + 32);
    const local = buf.readUInt32LE(p + 42), fname = buf.toString("utf8", p + 46, p + 46 + nlen);
    if (fname === name) {
      const start = local + 30 + buf.readUInt16LE(local + 26) + buf.readUInt16LE(local + 28);
      const data = buf.subarray(start, start + csize);
      return method === 0 ? Buffer.from(data) : method === 8 ? inflateRawSync(data) : null;
    }
    p += 46 + nlen + elen + clen;
  }
  return null;
}

/** The FHFA sheet's rows: 3-digit ZIP, year, quarter, index. */
export function parseHpiSheet(xml: string): { zip3: string; year: number; quarter: number; value: number }[] {
  const out: { zip3: string; year: number; quarter: number; value: number }[] = [];
  const rowRe = /<row [^>]*>(.*?)<\/row>/gs, cellRe = /<c r="([A-Z]+)\d+"[^>]*?(?:\/>|>(?:<v>([^<]*)<\/v>)?<\/c>)/g;
  for (const m of xml.matchAll(rowRe)) {
    const cells: Record<string, string> = {};
    for (const c of m[1].matchAll(cellRe)) if (c[2] !== undefined) cells[c[1]] = c[2];
    const zip = Number(cells.A), year = Number(cells.B), quarter = Number(cells.C), value = Number(cells.D);
    if (Number.isInteger(zip) && zip >= 0 && zip < 1000 && year > 1970 && quarter >= 1 && quarter <= 4 && value > 0)
      out.push({ zip3: String(zip).padStart(3, "0"), year, quarter, value });
  }
  return out;
}

let indexLoading: Promise<void> | null = null;
let indexCheckedAt = 0;
const quarterOf = (iso: string) => ({ year: Number(iso.slice(0, 4)), quarter: Math.floor((Number(iso.slice(5, 7)) - 1) / 3) + 1 });

/** Downloads FHFA's newest quarter when ours is more than ~5 months behind. Runs at most once a day; never throws. */
export function ensureHomePriceIndex(now: Date = new Date(), fetcher: typeof fetch = fetch): Promise<void> {
  if (indexLoading) return indexLoading;
  if (Date.now() - indexCheckedAt < 86_400_000) return Promise.resolve();
  indexCheckedAt = Date.now();
  indexLoading = (async () => {
    try {
      const [{ latest } = { latest: null }] = await db.select({ latest: sql<number | null>`max(${homePriceIndex.year} * 10 + ${homePriceIndex.quarter})` }).from(homePriceIndex);
      const q = quarterOf(isoDay(now)), cur = q.year * 10 + q.quarter;
      const behind = latest == null ? 99 : (Math.floor(cur / 10) - Math.floor(latest / 10)) * 4 + (cur % 10) - (latest % 10);
      if (behind < 2) return; // FHFA publishes about two months after a quarter ends
      const res = await fetcher(FHFA_URL, { signal: AbortSignal.timeout(60_000) });
      if (!res.ok) throw new Error(`FHFA ${res.status}`);
      const xml = unzipEntry(Buffer.from(await res.arrayBuffer()), "xl/worksheets/sheet1.xml");
      if (!xml) throw new Error("FHFA file had no sheet");
      const rows = parseHpiSheet(xml.toString("utf8"));
      if (rows.length < 10_000) throw new Error(`FHFA file looked short (${rows.length} rows)`);
      for (let i = 0; i < rows.length; i += 2000) {
        await db.insert(homePriceIndex).values(rows.slice(i, i + 2000).map((r) => ({ ...r, value: r.value.toFixed(2) })))
          .onConflictDoUpdate({ target: [homePriceIndex.zip3, homePriceIndex.year, homePriceIndex.quarter], set: { value: sql`excluded.value` } });
      }
      console.log(`home price index: loaded ${rows.length} rows`);
    } catch (e) {
      console.error("home price index:", (e as Error).message);
    } finally {
      indexLoading = null;
    }
  })();
  return indexLoading;
}

/** How much homes in this ZIP area moved from `from` to the newest quarter on file (1.05 = up 5%), with that quarter. Null when we have no index for the area. */
export async function indexChange(zip: string | undefined, from: string): Promise<{ ratio: number; latest: string } | null> {
  const zip3 = (zip ?? "").replace(/\D/g, "").slice(0, 3);
  if (zip3.length !== 3) return null;
  const rows = await db.select({ year: homePriceIndex.year, quarter: homePriceIndex.quarter, value: homePriceIndex.value })
    .from(homePriceIndex).where(eq(homePriceIndex.zip3, zip3));
  if (!rows.length) return null;
  const key = (r: { year: number; quarter: number }) => r.year * 10 + r.quarter;
  rows.sort((a, b) => key(a) - key(b));
  const last = rows[rows.length - 1], q = quarterOf(from), fromKey = q.year * 10 + q.quarter;
  const base = [...rows].reverse().find((r) => key(r) <= fromKey) ?? rows[0];
  const ratio = key(last) <= fromKey ? 1 : Number(last.value) / Number(base.value);
  return { ratio, latest: `${last.year} Q${last.quarter}` };
}

// ── Keeping values and mortgages current ──────────────────────────────────────

/** The value a home should show now: its base value moved by the area's price index (or the base value when there is no index). */
export async function indexedValue(row: { kind: string; details: unknown; baseValue: string; baseDate: string }): Promise<{ value: number; latest: string | null; ratio: number }> {
  const base = Number(row.baseValue);
  if (row.kind !== "home") return { value: base, latest: null, ratio: 1 };
  const ch = await indexChange((row.details as { zip?: string })?.zip, row.baseDate);
  if (!ch) return { value: base, latest: null, ratio: 1 };
  return { value: Math.round((base * ch.ratio) / 100) * 100, latest: ch.latest, ratio: ch.ratio };
}

/** Today's balance of a home's mortgage: the bank's for a linked loan, the paid-down statement balance for a typed one. */
export async function loanBalanceNow(userId: string, loan: Loan, today: string): Promise<number> {
  if (loan.mode === "linked") {
    if (!loan.accountId) return 0;
    const [a] = await db.select({ b: accounts.balanceCurrent }).from(accounts)
      .where(and(eq(accounts.id, loan.accountId), eq(accounts.userId, userId), isNull(accounts.deletedAt)));
    return a ? Math.abs(Number(a.b ?? 0)) : 0;
  }
  return amortizedBalance(loan, today);
}

/** Moves home values with the price index and pays down typed-in mortgages on their due dates. Returns true if any balance changed. */
export async function refreshProperties(userId: string, now: Date = new Date()): Promise<boolean> {
  void ensureHomePriceIndex(now);
  const today = isoDay(now);
  const rows = await db.select({ p: propertyAssets, balance: accounts.balanceCurrent }).from(propertyAssets)
    .innerJoin(accounts, eq(propertyAssets.accountId, accounts.id))
    .where(and(eq(propertyAssets.userId, userId), isNull(accounts.deletedAt)));
  let changed = false;
  for (const { p, balance } of rows) {
    if (p.kind === "home" && p.autoValue) {
      const v = await indexedValue(p);
      if (Math.abs(v.value - Number(balance ?? 0)) >= 1) {
        await db.update(accounts).set({ balanceCurrent: v.value.toFixed(2), updatedAt: now }).where(eq(accounts.id, p.accountId));
        await db.update(propertyAssets).set({ valuedAt: now, valueSource: "index" }).where(eq(propertyAssets.id, p.id));
        changed = true;
      }
    }
    const loan = p.loan as Loan | null;
    if (loan?.mode === "manual" && loan.accountId) {
      const bal = amortizedBalance(loan, today);
      const [m] = await db.select({ b: accounts.balanceCurrent }).from(accounts).where(and(eq(accounts.id, loan.accountId), isNull(accounts.deletedAt)));
      if (m && Math.abs(Number(m.b ?? 0) - bal) > 0.005) {
        await db.update(accounts).set({ balanceCurrent: bal.toFixed(2), updatedAt: now }).where(eq(accounts.id, loan.accountId));
        changed = true;
      }
    }
  }
  return changed;
}

/** When a home is deleted, the Mortgage account Folio made for it goes too. */
export async function removeOwnedMortgage(userId: string, accountId: string): Promise<void> {
  const [p] = await db.select({ loan: propertyAssets.loan }).from(propertyAssets)
    .where(and(eq(propertyAssets.accountId, accountId), eq(propertyAssets.userId, userId)));
  const loan = p?.loan as Loan | null;
  if (loan?.owned && loan.accountId)
    await db.update(accounts).set({ deletedAt: new Date(), updatedAt: new Date() }).where(and(eq(accounts.id, loan.accountId), eq(accounts.userId, userId)));
}
