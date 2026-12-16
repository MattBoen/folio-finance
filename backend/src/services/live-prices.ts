// Live prices for investment accounts.
// Plaid only reports a bank's own prices (often yesterday's close). While the market is open this keeps each investment
// account's balance current: Plaid's balance + shares x (live price - the bank's price). It is worked out fresh from Plaid
// every time, so a Plaid sync overwriting the balance can never make it drift or double count.
import { and, eq, isNull } from "drizzle-orm";
import { db } from "../db/client.js";
import { accounts, plaidItems } from "../db/schema.js";
import { plaid } from "./plaid-client.js";
import { decryptToken } from "./encryption.js";
import type { HoldingDetail } from "./investment-history.js";

// ── Pure helpers (no network, no database) ───────────────────────────────────

/** True from 9:30 to 16:00 New York time, Monday to Friday. (Holidays just return unchanged prices, which is harmless.) */
export function marketOpen(now: Date = new Date()): boolean {
  const parts = new Intl.DateTimeFormat("en-US", { timeZone: "America/New_York", weekday: "short", hour: "2-digit", minute: "2-digit", hour12: false }).formatToParts(now);
  const get = (t: string) => parts.find((p) => p.type === t)?.value ?? "";
  const day = get("weekday");
  if (day === "Sat" || day === "Sun") return false;
  const minutes = (Number(get("hour")) % 24) * 60 + Number(get("minute"));
  return minutes >= 9 * 60 + 30 && minutes < 16 * 60;
}

const LIVE_KINDS = new Set(["equity", "etf", "mutual fund"]);

/** A quote is only used when it is a real number and within reach of the bank's price (guards against splits and bad data). */
export function usableQuote(live: number | undefined, bankPrice: number): live is number {
  if (live === undefined || !Number.isFinite(live) || live <= 0) return false;
  if (!Number.isFinite(bankPrice) || bankPrice <= 0) return false;
  const ratio = live / bankPrice;
  return ratio > 0.7 && ratio < 1.43;
}

export interface Position { ticker: string | null; kind: string; quantity: number; price: number }

/** How many dollars the positions moved since the bank last priced them. */
export function liveChange(positions: Position[], quotes: Map<string, number>): { delta: number; priced: number } {
  let delta = 0;
  let priced = 0;
  for (const p of positions) {
    if (!p.ticker || !LIVE_KINDS.has(p.kind) || !Number.isFinite(p.quantity)) continue;
    const live = quotes.get(p.ticker);
    if (!usableQuote(live, p.price)) continue;
    delta += p.quantity * (live - p.price);
    priced++;
  }
  return { delta, priced };
}

/** Holdings re-priced with the latest quotes we have, so the Holdings list matches the account totals. */
export function applyQuotes(detail: HoldingDetail[], quotes: Map<string, number>): HoldingDetail[] {
  return detail.map((h) => {
    const live = h.ticker ? quotes.get(h.ticker) : undefined;
    if (!h.ticker || !LIVE_KINDS.has(h.kind) || !usableQuote(live, h.price)) return h;
    return { ...h, price: live, value: Math.round(h.quantity * live * 100) / 100 };
  });
}

// ── Quotes ───────────────────────────────────────────────────────────────────

const quoteCache = new Map<string, { price: number; at: number }>();
const quoteTtl = () => (marketOpen() ? 60_000 : 30 * 60_000);

async function fetchQuote(ticker: string): Promise<number | null> {
  const url = `https://query1.finance.yahoo.com/v8/finance/chart/${encodeURIComponent(ticker)}?range=1d&interval=1d`;
  const res = await fetch(url, { headers: { "User-Agent": "Mozilla/5.0" }, signal: AbortSignal.timeout(6_000) });
  if (!res.ok) return null;
  const json: any = await res.json();
  const price = json?.chart?.result?.[0]?.meta?.regularMarketPrice;
  return typeof price === "number" && price > 0 ? price : null;
}

/** Latest price per ticker. Failures are skipped quietly: that holding just keeps the bank's price. */
export async function getQuotes(tickers: string[]): Promise<Map<string, number>> {
  const out = new Map<string, number>();
  const todo: string[] = [];
  for (const t of new Set(tickers)) {
    const hit = quoteCache.get(t);
    if (hit && Date.now() - hit.at < quoteTtl()) out.set(t, hit.price);
    else todo.push(t);
  }
  for (let i = 0; i < todo.length; i += 6) {
    await Promise.all(
      todo.slice(i, i + 6).map(async (t) => {
        try {
          const p = await fetchQuote(t);
          if (p != null) { quoteCache.set(t, { price: p, at: Date.now() }); out.set(t, p); }
          else if (quoteCache.get(t)) out.set(t, quoteCache.get(t)!.price);
        } catch (err) {
          console.warn(`[live-prices] ${t} failed:`, (err as Error).message);
          if (quoteCache.get(t)) out.set(t, quoteCache.get(t)!.price);
        }
      })
    );
  }
  return out;
}

/** Every quote fetched so far (for re-pricing the Holdings list without another round of requests). */
export function cachedQuotes(): Map<string, number> {
  const m = new Map<string, number>();
  for (const [t, q] of quoteCache) m.set(t, q.price);
  return m;
}

// ── Keeping investment account balances current ──────────────────────────────

async function refreshUser(userId: string): Promise<void> {
  const items = await db.select().from(plaidItems).where(eq(plaidItems.userId, userId));
  const ours = await db
    .select({ id: accounts.id, plaidAccountId: accounts.plaidAccountId, balance: accounts.balanceCurrent })
    .from(accounts)
    .where(and(eq(accounts.userId, userId), eq(accounts.type, "investment"), isNull(accounts.deletedAt)));
  const byPlaid = new Map(ours.filter((a) => a.plaidAccountId).map((a) => [a.plaidAccountId!, a]));
  if (byPlaid.size === 0) return;

  const perAccount = new Map<string, { plaidBalance: number; positions: Position[] }>();
  for (const item of items) {
    try {
      const { data } = await plaid.investmentsHoldingsGet({ access_token: decryptToken(item.accessTokenEnc, item.accessTokenIv) });
      const secs = new Map(data.securities.map((s) => [s.security_id, s]));
      for (const a of data.accounts) {
        const mine = byPlaid.get(a.account_id);
        if (!mine || a.balances.current == null) continue;
        perAccount.set(mine.id, { plaidBalance: a.balances.current, positions: [] });
      }
      for (const h of data.holdings) {
        const mine = byPlaid.get(h.account_id);
        const slot = mine && perAccount.get(mine.id);
        if (!slot) continue;
        const s = secs.get(h.security_id);
        const isCash = s?.type === "cash" || (s?.is_cash_equivalent === true && !s?.ticker_symbol);
        slot.positions.push({ ticker: isCash ? null : (s?.ticker_symbol ?? null), kind: isCash ? "cash" : (s?.type ?? "other"), quantity: h.quantity, price: h.institution_price ?? 0 });
      }
    } catch (err: any) {
      console.warn(`[live-prices] item ${item.id} skipped:`, err?.response?.data?.error_code ?? err?.message);
    }
  }
  if (perAccount.size === 0) return;

  const tickers = [...perAccount.values()].flatMap((a) => a.positions.map((p) => p.ticker).filter((t): t is string => !!t));
  const quotes = await getQuotes(tickers);
  if (quotes.size === 0) return;

  for (const [id, a] of perAccount) {
    const { delta, priced } = liveChange(a.positions, quotes);
    if (priced === 0) continue;
    const next = (a.plaidBalance + delta).toFixed(2);
    const cur = ours.find((o) => o.id === id)?.balance;
    if (cur !== next) await db.update(accounts).set({ balanceCurrent: next }).where(eq(accounts.id, id));
  }
}

const state = new Map<string, { at: number; running?: Promise<void> }>();
const sleep = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));

/**
 * Call at the top of any route that shows balances. At most once every 90 seconds while the market is open (every 30 minutes
 * otherwise) it refreshes this user's investment balances. The caller waits up to 2.5 seconds for it, so a request is never held up long;
 * if it takes longer it finishes in the background and the next load has the new numbers.
 */
export async function ensureLiveInvestments(userId: string): Promise<void> {
  if (process.env.NODE_ENV === "test" || process.env.LIVE_PRICES === "off") return;
  const s = state.get(userId) ?? { at: 0 };
  const ttl = marketOpen() ? 90_000 : 30 * 60_000;
  if (!s.running && Date.now() - s.at >= ttl) {
    s.at = Date.now();
    s.running = refreshUser(userId)
      .catch((err) => console.warn("[live-prices] refresh failed:", err?.message ?? err))
      .finally(() => { const cur = state.get(userId); if (cur) cur.running = undefined; });
  }
  state.set(userId, s);
  if (s.running) await Promise.race([s.running, sleep(2_500)]);
}
