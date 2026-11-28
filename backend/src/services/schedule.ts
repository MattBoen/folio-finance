// Scheduled payments: the bills Folio finds leaving each checking account, the paychecks landing in it, and the
// payments you add yourself, laid out over the next weeks with the balance after each one, so you can see the
// lowest point coming up and whether the account runs short. Pure functions; the route loads the data.
import { detectRecurringBills, occurrences, type BillFrequency } from "./recurring.js";
import { detectRecurrence, daysBetween, isoDay, merchantKey, toTime, type InTxn } from "./insights.js";

export interface CheckingAccount { id: string; name: string; balance: number }
export interface CustomPayment {
  id: string; name: string; amount: number; direction: "out" | "in"; kind: "fixed" | "variable"; day: number;
  accountId: string | null; toAccountId: string | null; note: string | null;
}
export interface ScheduleItem {
  id: string; source: "detected" | "custom"; name: string; amount: number; direction: "out" | "in"; estimated: boolean;
  when: string; accountId: string | null; account: string | null; toAccountId: string | null; toAccount: string | null;
  hidden: boolean; note: string | null; day: number | null; kind: "fixed" | "variable"; nextDate: string | null;
}
export interface ScheduleEvent { date: string; name: string; amount: number; income: boolean; estimated: boolean; itemId: string; balance: number }
export interface AccountOutlook {
  id: string; name: string; balance: number; events: ScheduleEvent[]; due30: number; in30: number;
  lowest: { date: string; balance: number } | null; ok: boolean; short: number;
}

const r2 = (n: number) => Math.round(n * 100) / 100;
const FREQ_TEXT: Record<BillFrequency, string> = { weekly: "Every week", biweekly: "Every 2 weeks", semimonthly: "Twice a month", monthly: "Monthly", yearly: "Yearly" };
export const dayText = (day: number) => {
  if (day === 0) return "the last day";
  const s = day % 10 === 1 && day !== 11 ? "st" : day % 10 === 2 && day !== 12 ? "nd" : day % 10 === 3 && day !== 13 ? "rd" : "th";
  return `the ${day}${s}`;
};

/** Each date from `from` to `to` (inclusive) that falls on `day` of the month (0 = last day; 31 = the month's last day in short months). */
export function monthlyDates(day: number, from: string, to: string): string[] {
  const out: string[] = [];
  const [y, m] = from.split("-").map(Number);
  for (let k = 0; k < 14; k++) {
    const first = new Date(Date.UTC(y, m - 1 + k, 1)), dim = new Date(Date.UTC(first.getUTCFullYear(), first.getUTCMonth() + 1, 0)).getUTCDate();
    const d = isoDay(Date.UTC(first.getUTCFullYear(), first.getUTCMonth(), day === 0 ? dim : Math.min(day, dim)));
    if (d > to) break;
    if (d >= from) out.push(d);
  }
  return out;
}

/** Paychecks and other regular deposits into one account. */
export function detectDeposits(txns: InTxn[], now: string) {
  const groups = new Map<string, InTxn[]>();
  for (const t of txns) {
    if (t.amount >= 0 || t.isPending || t.isExcluded || t.category !== "Income") continue;
    const k = merchantKey(t.name); if (!k) continue;
    (groups.get(k) ?? groups.set(k, []).get(k)!).push(t);
  }
  const out: { key: string; name: string; amount: number; frequency: BillFrequency; lastDate: string; estimated: boolean }[] = [];
  for (const [key, list] of groups) {
    const rec = detectRecurrence(list.map((t) => ({ date: t.date, amount: -t.amount })));
    if (!rec || daysBetween(rec.last, now) > 45) continue;
    const estimated = list.filter((t) => Math.abs(-t.amount - rec.typical) <= rec.typical * 0.03).length / list.length < 0.8;
    out.push({ key, name: list[list.length - 1].name, amount: r2(rec.typical), frequency: rec.frequency, lastDate: rec.last, estimated });
  }
  return out;
}

export function buildSchedule(input: {
  now: string; days: number; checking: CheckingAccount[]; txns: InTxn[]; custom: CustomPayment[]; hidden: Set<string>; names: Map<string, string>;
}) {
  const { now, days, checking, txns, custom, hidden, names } = input;
  const end = isoDay(toTime(now) + days * 86_400_000), end30 = isoDay(toTime(now) + 30 * 86_400_000);
  const items: ScheduleItem[] = [];
  const events = new Map<string, ScheduleEvent[]>(checking.map((a) => [a.id, []]));
  const push = (acct: string | null, e: Omit<ScheduleEvent, "balance">) => { if (acct && events.has(acct)) events.get(acct)!.push({ ...e, balance: 0 }); };

  for (const a of checking) {
    const own = txns.filter((t) => t.accountId === a.id);
    for (const b of detectRecurringBills(own, now).items) {
      const id = `b:${a.id}:${b.id}`, isHidden = hidden.has(id);
      items.push({ id, source: "detected", name: b.name, amount: b.amount, direction: "out", estimated: b.estimated, when: `${FREQ_TEXT[b.frequency]} · next ${b.nextDate}`,
        accountId: a.id, account: a.name, toAccountId: null, toAccount: null, hidden: isHidden, note: null, day: null, kind: b.estimated ? "variable" : "fixed", nextDate: b.nextDate });
      if (!isHidden) for (const d of occurrences(b.lastDate, b.frequency, now, end)) push(a.id, { date: d, name: b.name, amount: b.amount, income: false, estimated: b.estimated, itemId: id });
    }
    for (const p of detectDeposits(own, now)) {
      const id = `p:${a.id}:${p.key}`, isHidden = hidden.has(id), dates = occurrences(p.lastDate, p.frequency, now, end);
      items.push({ id, source: "detected", name: p.name, amount: p.amount, direction: "in", estimated: p.estimated, when: `${FREQ_TEXT[p.frequency]}${dates[0] ? ` · next ${dates[0]}` : ""}`,
        accountId: a.id, account: a.name, toAccountId: null, toAccount: null, hidden: isHidden, note: null, day: null, kind: p.estimated ? "variable" : "fixed", nextDate: dates[0] ?? null });
      if (!isHidden) for (const d of dates) push(a.id, { date: d, name: p.name, amount: p.amount, income: true, estimated: p.estimated, itemId: id });
    }
  }
  for (const c of custom) {
    const id = `c:${c.id}`, dates = monthlyDates(c.day, now, end);
    items.push({ id, source: "custom", name: c.name, amount: c.amount, direction: c.direction, estimated: c.kind === "variable", when: `Monthly on ${dayText(c.day)}`,
      accountId: c.accountId, account: c.accountId ? names.get(c.accountId) ?? null : null, toAccountId: c.toAccountId, toAccount: c.toAccountId ? names.get(c.toAccountId) ?? null : null,
      hidden: false, note: c.note, day: c.day, kind: c.kind, nextDate: dates[0] ?? null });
    for (const d of dates) push(c.accountId, { date: d, name: c.name, amount: c.amount, income: c.direction === "in", estimated: c.kind === "variable", itemId: id });
  }

  const accounts: AccountOutlook[] = [];
  for (const a of checking) {
    const ev = events.get(a.id)!;
    if (!ev.length) continue;
    // Money out before money in on the same day: the cautious way to read a tight week.
    ev.sort((x, y) => x.date.localeCompare(y.date) || Number(x.income) - Number(y.income) || y.amount - x.amount);
    let bal = a.balance;
    for (const e of ev) { bal = r2(bal + (e.income ? e.amount : -e.amount)); e.balance = bal; }
    const within = ev.filter((e) => e.date <= end30);
    const low = within.reduce<ScheduleEvent | null>((m, e) => (!m || e.balance < m.balance ? e : m), null);
    const lowest = low ? { date: low.date, balance: low.balance } : null;
    accounts.push({
      id: a.id, name: a.name, balance: a.balance, events: ev,
      due30: r2(within.filter((e) => !e.income).reduce((t, e) => t + e.amount, 0)), in30: r2(within.filter((e) => e.income).reduce((t, e) => t + e.amount, 0)),
      lowest, ok: !low || low.balance >= 0, short: low && low.balance < 0 ? r2(-low.balance) : 0,
    });
  }
  items.sort((x, y) => Number(x.hidden) - Number(y.hidden) || (x.nextDate ?? "9").localeCompare(y.nextDate ?? "9"));
  return { today: now, days, accounts, items };
}
