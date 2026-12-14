// Pure functions: find the bills and subscriptions hiding in a year of transactions, and say when each is next due.
// No database access here so every rule can be unit-tested.
import { NON_SPENDING, isCardPayment } from "./categories.js";
import { daysBetween, detectRecurrence, isoDay, median, merchantKey, toTime, type InTxn } from "./insights.js";
import { knownService, type Service } from "./known-subscriptions.js";

export type BillFrequency = "weekly" | "biweekly" | "semimonthly" | "monthly" | "yearly";

export interface RecurringItem {
  /** Stable id (the merchant key), used by the app to hide something that isn't really a bill. */
  id: string;
  name: string;
  amount: number;              // what one charge usually is
  frequency: BillFrequency;
  monthly: number;             // what it costs per month, on average
  yearly: number;
  lastDate: string;
  nextDate: string;
  category: string;
  isSubscription: boolean;     // streaming, software, memberships: things you can cancel
  /** True when the amount varies a bit (utilities), so the app shows "about". */
  estimated: boolean;
  /** Set when the latest charge is noticeably different from the one before. */
  priceChange: { from: number; to: number } | null;
  count: number;
}

export interface UpcomingBill { id: string; name: string; amount: number; date: string; estimated: boolean }

export interface RecurringResult {
  items: RecurringItem[];
  monthlyTotal: number;
  yearlyTotal: number;
  subscriptionsMonthly: number;
  /** Everything due in the next 30 days, soonest first. */
  upcoming: UpcomingBill[];
  dueNext30: number;
  /** What is still due between today and the end of this month. */
  dueThisMonth: number;
}

const PER_MONTH: Record<BillFrequency, number> = { weekly: 52 / 12, biweekly: 26 / 12, semimonthly: 2, monthly: 1, yearly: 1 / 12 };
const SUBSCRIPTION_CATEGORY = "Subscriptions";
const r2 = (n: number) => Math.round(n * 100) / 100;

function addMonthsClamped(date: string, months: number): string {
  const [y, m, d] = date.split("-").map(Number);
  const first = new Date(Date.UTC(y, m - 1 + months, 1));
  const last = new Date(Date.UTC(first.getUTCFullYear(), first.getUTCMonth() + 1, 0)).getUTCDate();
  return isoDay(Date.UTC(first.getUTCFullYear(), first.getUTCMonth(), Math.min(d, last)));
}

/** The next time a charge is due, on or after `now`. */
export function nextDue(last: string, freq: BillFrequency, now: string): string {
  let next = last;
  for (let i = 0; i < 400; i++) {
    if (next >= now) return next;
    if (freq === "weekly") next = isoDay(toTime(next) + 7 * 86_400_000);
    else if (freq === "biweekly") next = isoDay(toTime(next) + 14 * 86_400_000);
    else if (freq === "semimonthly") next = isoDay(toTime(next) + 15 * 86_400_000);
    else if (freq === "monthly") next = addMonthsClamped(next, 1);
    else next = addMonthsClamped(next, 12);
  }
  return next;
}

/** Every date a bill falls on from `from` to `to`, for weekly-type bills that land more than once. */
export function occurrences(last: string, freq: BillFrequency, from: string, to: string): string[] {
  const out: string[] = [];
  let d = nextDue(last, freq, from);
  for (let i = 0; i < 12 && d <= to; i++) {
    out.push(d);
    if (freq === "weekly") d = isoDay(toTime(d) + 7 * 86_400_000);
    else if (freq === "biweekly") d = isoDay(toTime(d) + 14 * 86_400_000);
    else if (freq === "semimonthly") d = isoDay(toTime(d) + 15 * 86_400_000);
    else if (freq === "monthly") d = addMonthsClamped(d, 1);
    else d = addMonthsClamped(d, 12);
  }
  return out;
}

function displayName(names: string[]): string {
  // The shortest repeated name is usually the clean one ("Netflix" beats "NETFLIX.COM 866-579-7172 CA").
  const counts = new Map<string, number>();
  for (const n of names) counts.set(n, (counts.get(n) ?? 0) + 1);
  const best = [...counts.entries()].sort((a, b) => b[1] - a[1] || a[0].length - b[0].length)[0][0];
  const cleaned = best.replace(/\s+\d{3}[-\s]?\d{3}[-\s]?\d{4}.*$/, "").replace(/\s+[A-Z]{2}$/, "").trim();
  return cleaned || best;
}

/** Looser check for bills whose amount moves around (electric, water): steady monthly rhythm, amount within 40%. */
function looseMonthly(items: { date: string; amount: number }[]): { typical: number; last: string; count: number } | null {
  if (items.length < 3) return null;
  const sorted = [...items].sort((a, b) => a.date.localeCompare(b.date));
  const gaps: number[] = [];
  for (let i = 1; i < sorted.length; i++) gaps.push(daysBetween(sorted[i - 1].date, sorted[i].date));
  if (gaps.filter((g) => g >= 26 && g <= 35).length / gaps.length < 0.75) return null;
  const amounts = sorted.map((s) => Math.abs(s.amount));
  const typical = median(amounts);
  if (typical <= 0 || amounts.filter((a) => Math.abs(a - typical) <= typical * 0.4).length / amounts.length < 0.75) return null;
  return { typical, last: sorted[sorted.length - 1].date, count: sorted.length };
}

/** Yearly charges (insurance, annual plans): two charges about a year apart for about the same amount. */
function yearly(items: { date: string; amount: number }[]): { typical: number; last: string; count: number } | null {
  if (items.length < 2) return null;
  const sorted = [...items].sort((a, b) => a.date.localeCompare(b.date));
  const a = sorted[sorted.length - 2], b = sorted[sorted.length - 1];
  const gap = daysBetween(a.date, b.date);
  const x = Math.abs(a.amount), y = Math.abs(b.amount);
  if (gap < 350 || gap > 380 || Math.abs(x - y) > Math.max(x, y) * 0.15) return null;
  return { typical: y, last: b.date, count: sorted.length };
}

/** One repeating charge: the rows behind it, how often it comes and what it usually is. */
interface Series { rows: InTxn[]; freq: BillFrequency; typical: number; last: string; count: number; estimated: boolean }

const byDate = (rows: InTxn[]) => [...rows].sort((a, b) => a.date.localeCompare(b.date));

/** Charges of about the same price, biggest group first. A plan price stands out from one-off purchases this way. */
function priceClusters(rows: InTxn[], tolerance: number): InTxn[][] {
  const clusters: InTxn[][] = [];
  for (const t of [...rows].sort((a, b) => a.amount - b.amount)) {
    const c = clusters[clusters.length - 1];
    if (c && Math.abs(t.amount - c[0].amount) <= Math.max(0.05, c[0].amount * tolerance)) c.push(t);
    else clusters.push([t]);
  }
  return clusters.sort((a, b) => b.length - a.length || b[0].amount - a[0].amount);
}

/** Same day-ish every month (or every year), for about the same price. Two charges are enough for a known subscription. */
function steady(rows: InTxn[], minCount: number): Series | null {
  if (rows.length < minCount) return null;
  const sorted = byDate(rows);
  const gaps = sorted.slice(1).map((t, i) => daysBetween(sorted[i].date, t.date));
  const typical = median(sorted.map((t) => t.amount));
  if (sorted.filter((t) => Math.abs(t.amount - typical) <= typical * 0.25).length / sorted.length < 0.75) return null;
  const share = (lo: number, hi: number) => gaps.filter((g) => g >= lo && g <= hi).length / gaps.length;
  const freq: BillFrequency | null = share(26, 35) >= 0.75 ? "monthly" : share(350, 380) >= 0.75 ? "yearly" : null;
  if (!freq) return null;
  const latest = sorted[sorted.length - 1];
  return { rows: sorted, freq, typical: freq === "yearly" ? latest.amount : typical, last: latest.date, count: sorted.length, estimated: false };
}

/** A bill that stopped months ago isn't coming up anymore. */
function isStale(s: Series, now: string): boolean {
  const limit = s.freq === "yearly" ? 400 : s.freq === "monthly" ? (s.count === 1 ? 40 : 75) : 45;
  return daysBetween(s.last, now) > limit;
}

/**
 * A subscription we know by name (Prime, Claude, Netflix...). The same company can also charge one-off amounts
 * (API credits, rentals), so the plan price is picked out from those, and a single recent charge is enough.
 */
function serviceSeries(service: Service, rows: InTxn[], now: string): Series[] {
  const whole = steady(rows, 2);
  if (whole && !isStale(whole, now)) return [whole];

  const found = priceClusters(rows, 0.03)
    .map((c) => steady(c, 2))
    .filter((s): s is Series => s != null && !isStale(s, now));
  if (found.length) return found;

  const latest = byDate(rows)[rows.length - 1];
  // Companies that also sell credits or one-off items need a plan-sized charge before we call it a subscription.
  if (service.alsoSellsOneOffs && latest.amount < 15) return [];
  const freq: BillFrequency = latest.amount >= service.yearlyFrom ? "yearly" : "monthly";
  const single: Series = { rows: [latest], freq, typical: latest.amount, last: latest.date, count: 1, estimated: false };
  return isStale(single, now) ? [] : [single];
}

/** Every other merchant: the rhythm rules for regular bills. */
function billSeries(list: InTxn[]): Series | null {
  const series = list.map((t) => ({ date: t.date, amount: t.amount }));
  const rec = detectRecurrence(series);
  if (rec) {
    // Steady rhythm but the amount drifts (a utility bill): show it as "about".
    const estimated = list.filter((t) => Math.abs(t.amount - rec.typical) <= rec.typical * 0.05).length / list.length < 0.8;
    return { rows: list, freq: rec.frequency, typical: rec.typical, last: rec.last, count: rec.count, estimated };
  }
  const loose = looseMonthly(series);
  if (loose) return { rows: list, freq: "monthly", typical: loose.typical, last: loose.last, count: loose.count, estimated: true };
  const yr = yearly(series);
  return yr ? { rows: list, freq: "yearly", typical: yr.typical, last: yr.last, count: yr.count, estimated: false } : null;
}

/** Categories where the very same price every month, mixed in with ordinary purchases, means a membership. */
const MEMBERSHIP_LIKE = new Set(["Dining", "Shopping", "Entertainment", "Health", "Transport"]);

function addTo<K>(map: Map<K, InTxn[]>, key: K, t: InTxn) {
  const g = map.get(key);
  if (g) g.push(t); else map.set(key, [t]);
}

export function detectRecurringBills(txns: InTxn[], now: string): RecurringResult {
  const groups = new Map<string, InTxn[]>();
  const services = new Map<Service, InTxn[]>();
  for (const t of txns) {
    if (t.isExcluded || t.isPending || t.amount <= 0) continue;           // money going out, settled
    if (NON_SPENDING.has(t.category) || isCardPayment(t.name)) continue;  // not transfers or card payoffs
    if (t.accountType === "investment") continue;
    const service = knownService(`${t.name} ${t.merchant ?? ""}`);
    if (service) { addTo(services, service, t); continue; }
    const k = merchantKey(t.name);
    if (k) addTo(groups, k, t);
  }

  const items: RecurringItem[] = [];
  const add = (id: string, name: string, s: Series, subscription: boolean | null) => {
    if (isStale(s, now)) return;
    const sorted = byDate(s.rows);
    const latest = sorted[sorted.length - 1].amount, before = sorted.length > 1 ? sorted[sorted.length - 2].amount : latest;
    const priceChange = Math.abs(latest - before) >= Math.max(0.5, before * 0.05) && !s.estimated ? { from: r2(before), to: r2(latest) } : null;
    const category = subscription ? SUBSCRIPTION_CATEGORY : sorted[sorted.length - 1].category;
    const monthly = s.typical * PER_MONTH[s.freq];
    items.push({
      id,
      name,
      amount: r2(s.typical),
      frequency: s.freq,
      monthly: r2(monthly),
      yearly: r2(monthly * 12),
      lastDate: s.last,
      nextDate: nextDue(s.last, s.freq, now),
      category,
      isSubscription: subscription ?? category === SUBSCRIPTION_CATEGORY,
      estimated: s.estimated,
      priceChange,
      count: s.count,
    });
  };

  for (const [service, rows] of services) {
    serviceSeries(service, rows, now).forEach((s, i) => add(i === 0 ? `sub:${service.id}` : `sub:${service.id}:${Math.round(s.typical * 100)}`, service.name, s, true));
  }

  const leftover = new Map<string, InTxn[]>();
  for (const [key, list] of groups) {
    const s = billSeries(list);
    if (s) add(key, displayName(list.map((t) => t.name)), s, null);
    else for (const t of list) addTo(leftover, merchantKey(t.merchant || t.name), t);
  }
  // A membership hiding among ordinary purchases at the same place: the exact same price, month after month.
  for (const [key, list] of leftover) {
    priceClusters(list, 0.005).forEach((cluster) => {
      const s = steady(cluster, 3);
      if (!s || s.freq !== "monthly") return;
      const category = byDate(s.rows)[s.rows.length - 1].category;
      add(`${key}:${Math.round(s.typical * 100)}`, displayName(cluster.map((t) => t.merchant || t.name)), s, MEMBERSHIP_LIKE.has(category) ? true : null);
    });
  }
  items.sort((a, b) => b.monthly - a.monthly);

  const end30 = isoDay(toTime(now) + 30 * 86_400_000);
  const endMonth = isoDay(Date.UTC(Number(now.slice(0, 4)), Number(now.slice(5, 7)), 0));
  const upcoming: UpcomingBill[] = [];
  let dueThisMonth = 0;
  for (const it of items) {
    for (const date of occurrences(it.lastDate, it.frequency, now, end30)) {
      upcoming.push({ id: it.id, name: it.name, amount: it.amount, date, estimated: it.estimated });
      if (date <= endMonth) dueThisMonth += it.amount;
    }
  }
  upcoming.sort((a, b) => a.date.localeCompare(b.date) || b.amount - a.amount);

  const monthlyTotal = items.reduce((t, i) => t + i.monthly, 0);
  return {
    items,
    monthlyTotal: r2(monthlyTotal),
    yearlyTotal: r2(monthlyTotal * 12),
    subscriptionsMonthly: r2(items.filter((i) => i.isSubscription).reduce((t, i) => t + i.monthly, 0)),
    upcoming,
    dueNext30: r2(upcoming.reduce((t, u) => t + u.amount, 0)),
    dueThisMonth: r2(dueThisMonth),
  };
}
