import type { AppLanguage, ImportBrowserId } from './types'

/** Order shown in the import picker. Arc and Dia stay first; the rest follow install share. */
export const IMPORT_BROWSER_IDS: ImportBrowserId[] = [
  'arc',
  'dia',
  'chrome',
  'edge',
  'safari',
  'firefox',
  'brave',
  'opera',
  'vivaldi',
  'chromium'
]

export function emptyImportProfileSelection(): Record<ImportBrowserId, string[]> {
  const selection = {} as Record<ImportBrowserId, string[]>
  for (const id of IMPORT_BROWSER_IDS) selection[id] = []
  return selection
}

/** Chromium-family browsers can copy cookies, site storage, and unpacked extensions. */
export function importBrowserSupportsAccountData(id: ImportBrowserId): boolean {
  return id !== 'firefox' && id !== 'safari'
}

export function importBrowserTitle(
  id: ImportBrowserId,
  lang: AppLanguage,
  dataRoot?: string | null
): string {
  const root = dataRoot || ''
  if (id === 'opera' && /operagx|opera gx/i.test(root)) return 'Opera GX'
  if (id === 'chrome' && /canary|chrome sxs|google-chrome-unstable/i.test(root)) {
    return 'Chrome Canary'
  }
  if (id === 'edge' && /edge beta/i.test(root)) return 'Edge Beta'

  const zh = lang === 'zh-CN'
  switch (id) {
    case 'arc':
      return 'Arc'
    case 'dia':
      return 'Dia'
    case 'chrome':
      return 'Chrome'
    case 'edge':
      return 'Edge'
    case 'safari':
      return 'Safari'
    case 'firefox':
      return 'Firefox'
    case 'brave':
      return 'Brave'
    case 'opera':
      return 'Opera'
    case 'vivaldi':
      return 'Vivaldi'
    case 'chromium':
      return zh ? 'Chromium' : 'Chromium'
  }
}

export function importBrowserTagline(id: ImportBrowserId, lang: AppLanguage): string {
  const zh = lang === 'zh-CN'
  switch (id) {
    case 'arc':
      return zh ? '空间、登录态、扩展与书签' : 'Spaces, logins, extensions & bookmarks'
    case 'dia':
      return zh ? '配置、登录态、扩展与书签' : 'Profiles, logins, extensions & bookmarks'
    case 'firefox':
    case 'safari':
      return zh ? '收藏栏、书签与历史' : 'Favorites, bookmarks & history'
    default:
      return zh ? '配置、登录态、扩展与书签' : 'Profiles, logins, extensions & bookmarks'
  }
}
