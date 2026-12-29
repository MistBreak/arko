export const HEADLINE = ["Room to", "browse."] as const;
export const TAGLINE = HEADLINE.join(" ");

export const base = (import.meta.env?.BASE_URL ?? "/").replace(/\/$/, "");
export const homeUrl = (site: URL | undefined) => new URL(`${base}/`, site).href;

export const PAGES = {
  home: "",
  try: "try/",
  cli: "cli/",
  arc: "arc/",
  linux: "linux/",
  zh: "zh/",
  zhDownloads: "zh/downloads/",
  benchmarks: "benchmarks/",
  agentBench: "benchmarks/agents/",
  downloads: "downloads/",
  notes: "release-notes/",
  vsDia: "vs/dia/",
  vsHelium: "vs/helium/",
  vsChrome: "vs/chrome/",
  vsZen: "vs/zen/",
  vsBrave: "vs/brave/",
  importFromArc: "guides/import-from-arc/",
  noAi: "guides/browser-without-ai/",
  claudeBrowser: "guides/claude-code-browser/",
  press: "press/",
  privacy: "privacy/",
  terms: "terms/",
} as const;
export const pagePath = (page: keyof typeof PAGES) => `${base}/${PAGES[page]}`;
export const mdMirrorUrl = (page: keyof typeof PAGES, site: URL | undefined) => {
  const slug = PAGES[page].replace(/\/$/, "");
  return new URL(`${slug || "index"}.md`, homeUrl(site)).href;
};
