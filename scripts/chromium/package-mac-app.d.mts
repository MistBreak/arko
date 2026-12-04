export function computeSha512Base64(filePath: string): string
export function renderLatestMacYml(params: {
  version: string
  zipName: string
  zipSha512: string
  zipSize: number
  dmgName?: string
  dmgSha512?: string
  dmgSize?: number
  releaseDate?: string
}): string
