import { applyQuotes, liveChange, marketOpen, usableQuote } from "../src/services/live-prices.js";
import type { HoldingDetail } from "../src/services/investment-history.js";

const pos = (over: object = {}) => ({ ticker: "VTI", kind: "etf", quantity: 10, price: 100, ...over });

describe("marketOpen", () => {
  it("is open on a weekday between 9:30 and 16:00 New York time", () => {
    expect(marketOpen(new Date("2026-12-16T15:00:00Z"))).toBe(true);  // 10:00 ET Wednesday
    expect(marketOpen(new Date("2026-12-16T14:29:00Z"))).toBe(false); // 9:29 ET
    expect(marketOpen(new Date("2026-12-16T21:00:00Z"))).toBe(false); // 16:00 ET
  });
  it("is closed on weekends", () => {
    expect(marketOpen(new Date("2026-12-19T16:00:00Z"))).toBe(false);
  });
});

describe("liveChange", () => {
  it("adds up shares x (live - bank price) for stocks, ETFs and funds", () => {
    const q = new Map([["VTI", 102], ["AAPL", 190]]);
    const r = liveChange([pos(), pos({ ticker: "AAPL", kind: "equity", quantity: 2, price: 200 })], q);
    expect(r.delta).toBeCloseTo(10 * 2 + 2 * -10);
    expect(r.priced).toBe(2);
  });
  it("leaves cash, bonds and unquoted holdings alone", () => {
    const q = new Map([["VTI", 102]]);
    const r = liveChange([pos({ ticker: null, kind: "cash" }), pos({ ticker: "BND", kind: "fixed income" }), pos({ ticker: "XYZ" })], q);
    expect(r).toEqual({ delta: 0, priced: 0 });
  });
  it("ignores wild quotes", () => {
    expect(usableQuote(300, 100)).toBe(false);
    expect(usableQuote(NaN, 100)).toBe(false);
    expect(usableQuote(101, 0)).toBe(false);
    expect(usableQuote(101, 100)).toBe(true);
  });
});

describe("applyQuotes", () => {
  it("re-prices a holding and keeps everything else as is", () => {
    const d: HoldingDetail[] = [
      { accountId: "a", ticker: "VTI", name: "VTI", kind: "etf", quantity: 10, price: 100, value: 1000, costBasis: 800 },
      { accountId: "a", ticker: null, name: "Cash", kind: "cash", quantity: 50, price: 1, value: 50, costBasis: null },
    ];
    const out = applyQuotes(d, new Map([["VTI", 110]]));
    expect(out[0]).toMatchObject({ price: 110, value: 1100, costBasis: 800 });
    expect(out[1]).toEqual(d[1]);
  });
});
