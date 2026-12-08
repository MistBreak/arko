export type LaunchValue = string | number | boolean | null | undefined;

export type LaunchArguments = {
  isDemo: boolean;
  browseOpen: string | null;
  browseQuery: string | null;
  browseSurface: string | null;
  browseTab: number | null;
  browseToolbar: boolean;
  browseReader: boolean;
  browseIncognito: boolean;
  browseDelayMs: number;
  browseDeck: boolean;
  browseDeckOpen: number | null;
  browseDeckPull: number | null;
  browsePlus: boolean;
  browseOverlay: string | null;
  browseResearch: string | null;
  voiceHeard: string | null;
  browseSteps: number[];
  browseStepGapMs: number;
  deckScript: string | null;
  showsOnboarding: boolean;
  openSheet: string | null;
  opensSettings: boolean;
  settingsPage: string | null;
  restingStart: boolean;
  collapseBar: boolean;
  color: string | null;
  interfaceStyle: string | null;
  colorScheme: string | null;
  glassClarity: string | null;
  toast: string | null;
  trustedSitesSample: boolean;
  pagerFreeze: number | null;
  pagerScript: boolean;
  loadFreeze: number | null;
  scrollProbe: string | null;
  demoScale: number;
  openingCard: boolean;
  oneContainerScroll: boolean;
  redesign: boolean;
  pillHold: boolean;
  keyboardWarmDelaySeconds: number | null;
};

export const LAUNCH_TIMING = { delaySeconds: 6, stepGapSeconds: 1.5, deckOpenMs: 3000, sheetMs: 600, toastMs: 1500, deckScriptStartMs: 1200, snapWaitMs: 5000 } as const;

const FALSE_WORDS = new Set(["false", "no", "0"]);

function text(values: Record<string, LaunchValue>, key: string): string | null {
  const value = values[key];
  if (value === null || value === undefined) return null;
  const trimmed = String(value).trim();
  return trimmed ? trimmed : null;
}

function raw(values: Record<string, LaunchValue>, key: string): string | null {
  const value = values[key];
  return value === null || value === undefined ? null : String(value);
}

function flag(values: Record<string, LaunchValue>, key: string): boolean {
  const value = values[key];
  if (value === null || value === undefined) return false;
  if (typeof value === "boolean") return value;
  if (typeof value === "number") return Math.trunc(value) !== 0;
  return !FALSE_WORDS.has(String(value).trim().toLowerCase());
}

function number(values: Record<string, LaunchValue>, key: string): number | null {
  const value = text(values, key);
  if (value === null) return null;
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : null;
}

const whole = (values: Record<string, LaunchValue>, key: string): number | null => {
  const value = number(values, key);
  return value === null ? null : Math.trunc(value);
};

export function parseLaunchArguments(values: Record<string, LaunchValue>): LaunchArguments {
  const isDemo = flag(values, "ArkoDemo");
  return {
    isDemo,
    browseOpen: text(values, "BrowseOpen"),
    browseQuery: raw(values, "BrowseQuery"),
    browseSurface: text(values, "BrowseSurface"),
    browseTab: whole(values, "BrowseTab"),
    browseToolbar: flag(values, "BrowseToolbar"),
    browseReader: flag(values, "BrowseReader"),
    browseIncognito: flag(values, "BrowseIncognito"),
    browseDelayMs: (number(values, "BrowseDelay") ?? LAUNCH_TIMING.delaySeconds) * 1000,
    browseDeck: flag(values, "BrowseDeck"),
    browseDeckOpen: whole(values, "BrowseDeckOpen"),
    browseDeckPull: whole(values, "BrowseDeckPull"),
    browsePlus: flag(values, "BrowsePlus"),
    browseOverlay: raw(values, "BrowseOverlay"),
    browseResearch: text(values, "BrowseResearch"),
    voiceHeard: text(values, "ArkoVoiceHeard"),
    browseSteps: (text(values, "BrowseSteps") ?? "")
      .split(",")
      .map((step) => step.trim())
      .filter((step) => /^-?\d+$/.test(step))
      .map(Number),
    browseStepGapMs: (number(values, "BrowseStepGap") ?? LAUNCH_TIMING.stepGapSeconds) * 1000,
    deckScript: text(values, "ArkoDeck"),
    showsOnboarding: flag(values, "ArkoOnboarding"),
    openSheet: text(values, "ArkoOpenSheet"),
    opensSettings: flag(values, "ArkoOpenSettings"),
    settingsPage: text(values, "ArkoSettingsPage"),
    restingStart: flag(values, "ArkoRestingStart"),
    collapseBar: flag(values, "ArkoCollapseBar"),
    color: text(values, "ArkoColor"),
    interfaceStyle: text(values, "ArkoInterfaceStyle"),
    colorScheme: text(values, "ArkoColorScheme"),
    glassClarity: text(values, "ArkoGlassClarity"),
    toast: text(values, "ArkoToast"),
    trustedSitesSample: flag(values, "ArkoTrustedSites"),
    pagerFreeze: isDemo ? number(values, "BrowsePagerFreeze") : null,
    pagerScript: isDemo && flag(values, "BrowsePagerScript"),
    loadFreeze: isDemo ? number(values, "BrowseLoadFreeze") : null,
    scrollProbe: isDemo ? text(values, "ScrollProbe") : null,
    demoScale: isDemo ? Math.max(0, whole(values, "ArkoDemoScale") ?? 0) : 0,
    openingCard: flag(values, "ArkoOpeningCard"),
    oneContainerScroll: flag(values, "ArkoOneContainerScroll"),
    redesign: flag(values, "ArkoRedesign"),
    pillHold: flag(values, "ArkoPillHold"),
    keyboardWarmDelaySeconds: isDemo ? number(values, "ArkoKeyboardWarmDelay") : null,
  };
}

export const NO_LAUNCH_ARGUMENTS = parseLaunchArguments({});

export type DeckStep = { kind: string; argument: string | null };

export const deckSteps = (script: string): DeckStep[] =>
  script
    .split(",")
    .map((step) => step.trim())
    .filter(Boolean)
    .map((step) => {
      const [kind, argument] = step.split(":");
      return { kind: kind!, argument: argument ?? null };
    });

export const TRUSTED_SITES_SAMPLE = ["nytimes.com", "theverge.com", "bbc.co.uk"] as const;
