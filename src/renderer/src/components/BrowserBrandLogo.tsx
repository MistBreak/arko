import React from 'react'
import type { ImportBrowserId } from '@shared/types'
import arcLogo from '../assets/browsers/arc.png'
import braveLogo from '../assets/browsers/brave.svg'
import chromeLogo from '../assets/browsers/chrome.svg'
import chromiumLogo from '../assets/browsers/chromium.svg'
import diaLogo from '../assets/browsers/dia.png'
import edgeLogo from '../assets/browsers/edge.svg'
import firefoxLogo from '../assets/browsers/firefox.svg'
import operaLogo from '../assets/browsers/opera.svg'
import safariLogo from '../assets/browsers/safari.png'
import vivaldiLogo from '../assets/browsers/vivaldi.svg'

interface LogoSpec {
  src: string
  /** Whether the official asset is a full-bleed square tile that should be clipped to an app-icon squircle. */
  squircleTile?: 'light' | 'dark'
  /** Optical scale inside the size×size frame so circular/shield marks match squircle visual weight. */
  scale?: number
}

const BROWSER_LOGOS: Record<ImportBrowserId, LogoSpec> = {
  arc: { src: arcLogo, squircleTile: 'light' },
  dia: { src: diaLogo, squircleTile: 'dark' },
  chrome: { src: chromeLogo, scale: 0.92 },
  edge: { src: edgeLogo, scale: 1 },
  safari: { src: safariLogo, squircleTile: 'light' },
  firefox: { src: firefoxLogo, scale: 0.94 },
  brave: { src: braveLogo, scale: 0.94 },
  opera: { src: operaLogo, scale: 0.92 },
  vivaldi: { src: vivaldiLogo, scale: 1 },
  chromium: { src: chromiumLogo, scale: 0.92 }
}

/**
 * Official browser brand icons sourced from each vendor's official brand/product assets.
 */
const BrowserBrandLogo: React.FC<{ id: ImportBrowserId; size?: number }> = ({
  id,
  size = 36
}) => {
  const spec = BROWSER_LOGOS[id]

  if (spec.squircleTile) {
    const radius = Math.round(size * 0.24)
    const insetRing =
      spec.squircleTile === 'dark'
        ? 'inset 0 0 0 1px rgba(255, 255, 255, 0.16)'
        : 'inset 0 0 0 1px rgba(0, 0, 0, 0.08)'

    return (
      <span
        aria-hidden
        className="relative inline-flex shrink-0 select-none overflow-hidden"
        style={{ width: size, height: size, borderRadius: radius }}
      >
        <img
          src={spec.src}
          alt=""
          draggable={false}
          className="block h-full w-full object-cover"
        />
        <span
          className="pointer-events-none absolute inset-0"
          style={{ borderRadius: radius, boxShadow: insetRing }}
        />
      </span>
    )
  }

  const innerSize = Math.round(size * (spec.scale ?? 1))

  return (
    <span
      aria-hidden
      className="inline-flex shrink-0 select-none items-center justify-center"
      style={{ width: size, height: size }}
    >
      <img
        src={spec.src}
        alt=""
        draggable={false}
        style={{ width: innerSize, height: innerSize }}
        className="block object-contain"
      />
    </span>
  )
}

export { BrowserBrandLogo }
