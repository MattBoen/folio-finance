// Subscriptions recognised by name, however the bank writes them. Add a line here when one is missed.
export interface Service {
  id: string;
  name: string;
  re: RegExp;
  /** A single charge this large is taken to be a yearly plan. */
  yearlyFrom: number;
  /** Also sells credits, rentals or apps, so a small lone charge proves nothing. */
  alsoSellsOneOffs?: boolean;
}

const s = (id: string, name: string, re: RegExp, extra: Partial<Service> = {}): Service => ({ id, name, re, yearlyFrom: 60, ...extra });
const NEVER = Number.POSITIVE_INFINITY;

const SERVICES: Service[] = [
  s("amazon-prime", "Amazon Prime", /(amazon|amzn)\s*\.?\s*prime(?!\s*(video\s*(rent|buy|channel)|now|pantry))|prime\s+member/i),
  s("prime-video", "Prime Video", /prime\s*video/i, { alsoSellsOneOffs: true }),
  s("anthropic", "Anthropic (Claude)", /anthropic|claude\.ai|claude\s+(pro|max|subscription)/i, { alsoSellsOneOffs: true, yearlyFrom: NEVER }),
  s("openai", "ChatGPT", /openai|chatgpt/i, { alsoSellsOneOffs: true, yearlyFrom: NEVER }),
  s("apple", "Apple", /apple\.com\/bill|itunes/i, { alsoSellsOneOffs: true }),
  s("netflix", "Netflix", /netflix/i),
  s("spotify", "Spotify", /spotify/i),
  s("hulu", "Hulu", /\bhulu/i),
  s("disney", "Disney+", /disney\s*(\+|plus)/i, { yearlyFrom: 80 }),
  s("max", "Max", /hbo\s*max|help\.max\.com/i, { yearlyFrom: 80 }),
  s("youtube-tv", "YouTube TV", /youtube\s*tv/i, { yearlyFrom: NEVER }),
  s("youtube", "YouTube Premium", /youtube\s*(premium|music)|youtubepremium/i),
  s("google-one", "Google One", /google\s*\*?\s*(one|storage)\b/i),
  s("paramount", "Paramount+", /paramount\s*(\+|plus)/i),
  s("peacock", "Peacock", /peacock\s*(tv|premium)|peacocktv/i),
  s("crunchyroll", "Crunchyroll", /crunchyroll/i),
  s("siriusxm", "SiriusXM", /sirius\s*xm|siriusxm/i),
  s("audible", "Audible", /\baudible/i, { alsoSellsOneOffs: true, yearlyFrom: 100 }),
  s("kindle-unlimited", "Kindle Unlimited", /kindle\s*unl/i),
  s("microsoft-365", "Microsoft 365", /microsoft\s*\*?\s*(365|office)|office\s*365/i),
  s("game-pass", "Xbox Game Pass", /game\s*pass|xbox\s*(live|ultimate)/i),
  s("playstation-plus", "PlayStation Plus", /playstation\s*(plus|network)/i, { alsoSellsOneOffs: true }),
  s("adobe", "Adobe", /\badobe/i, { yearlyFrom: 100 }),
  s("dropbox", "Dropbox", /dropbox/i),
  s("canva", "Canva", /\bcanva\b/i),
  s("notion", "Notion", /notion\s*(labs|so)/i),
  s("github", "GitHub", /github/i, { alsoSellsOneOffs: true }),
  s("cursor", "Cursor", /cursor\s*(ai|\.com|,\s*ai)/i, { alsoSellsOneOffs: true, yearlyFrom: NEVER }),
  s("midjourney", "Midjourney", /midjourney/i, { yearlyFrom: 90 }),
  s("perplexity", "Perplexity", /perplexity/i, { yearlyFrom: 100 }),
  s("duolingo", "Duolingo", /duolingo/i),
  s("patreon", "Patreon", /patreon/i, { yearlyFrom: NEVER }),
  s("twitch", "Twitch", /\btwitch/i, { alsoSellsOneOffs: true }),
  s("discord", "Discord Nitro", /discord/i),
  s("walmart-plus", "Walmart+", /walmart\s*\+|walmart\s*plus|wmt\s*plus/i),
  s("dashpass", "DashPass", /dashpass/i),
  s("uber-one", "Uber One", /uber\s*\*?\s*one\b/i),
  s("instacart-plus", "Instacart+", /instacart\s*(\+|plus)/i),
  s("planet-fitness", "Planet Fitness", /planet\s*fit/i, { yearlyFrom: NEVER }),
  s("anytime-fitness", "Anytime Fitness", /anytime\s*fit/i, { yearlyFrom: NEVER }),
  s("peloton", "Peloton", /peloton/i, { alsoSellsOneOffs: true, yearlyFrom: 200 }),
  s("strava", "Strava", /\bstrava/i, { yearlyFrom: 40 }),
  s("nytimes", "The New York Times", /nytimes|new york times/i),
  s("nordvpn", "NordVPN", /nordvpn/i, { yearlyFrom: 40 }),
  s("expressvpn", "ExpressVPN", /expressvpn/i, { yearlyFrom: 60 }),
  s("1password", "1Password", /1password/i, { yearlyFrom: 30 }),
];

export function knownService(text: string): Service | null {
  return SERVICES.find((x) => x.re.test(text)) ?? null;
}
