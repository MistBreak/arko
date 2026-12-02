import React, { useId } from 'react'

interface Props {
  size?: number
  isDark?: boolean
  monochrome?: boolean
  className?: string
}

const TILE_SQUIRCLE_PATH =
  'M 381.79 100.00 L 642.21 100.00 C 723.35 100.00, 763.92 100.00, 807.59 113.81 C 855.28 131.16, 892.84 168.72, 910.19 216.41 C 924.00 260.08, 924.00 300.65, 924.00 381.79 L 924.00 642.21 C 924.00 723.35, 924.00 763.92, 910.19 807.59 C 892.84 855.28, 855.28 892.84, 807.59 910.19 C 763.92 924.00, 723.35 924.00, 642.21 924.00 L 381.79 924.00 C 300.65 924.00, 260.08 924.00, 216.41 910.19 C 168.72 892.84, 131.16 855.28, 113.81 807.59 C 100.00 763.92, 100.00 723.35, 100.00 642.21 L 100.00 381.79 C 100.00 300.65, 100.00 260.08, 113.81 216.41 C 131.16 168.72, 168.72 131.16, 216.41 113.81 C 260.08 100.00, 300.65 100.00, 381.79 100.00 Z'

const ARKO_MARK_PATH =
  'M 214 726 C 242 482, 322 204, 512 204 C 702 204, 782 482, 810 726 C 816 774, 780 800, 730 792 C 704 788, 678 776, 652 762 L 400 628 Q 385 620, 383 637 L 376 728 C 372 769, 348 794, 308 794 L 280 794 C 235 794, 208 768, 214 726 Z M 512 358 C 450 358, 415 426, 401 492 Q 397 510, 413 519 L 617 627 Q 634 636, 631 617 C 610 472, 574 358, 512 358 Z'

const RIGHT_PILLAR_POLY =
  'M 490 180 L 850 180 L 850 800 L 802 786 C 750 740, 690 684, 630 628 C 610 472, 574 358, 512 358 L 490 358 Z'

const LEFT_RIBBON_POLY =
  'M 170 830 L 170 180 L 700 180 L 684 282 C 618 295, 560 324, 512 358 C 450 358, 415 426, 401 492 C 392 536, 387 586, 383 637 L 372 830 Z'

const HEEL_CREASE_PATH = 'M 798 782 C 748 738, 689 683, 630 628'
const CROWN_CREASE_PATH = 'M 684 282 C 618 295, 560 324, 512 358'

export const AppIcon: React.FC<Props> = ({
  size = 84,
  isDark = false,
  monochrome = false,
  className = ''
}) => {
  const uid = useId().replace(/:/g, '')
  const tileSurfId = `arko-ts-${uid}`
  const tileZenithId = `arko-tz-${uid}`
  const tileOrchidId = `arko-to-${uid}`
  const tileBevelId = `arko-tb-${uid}`
  const wingCrossId = `arko-wc-${uid}`
  const rightPillarId = `arko-rp-${uid}`
  const leftRibbonId = `arko-lr-${uid}`
  const markRimId = `arko-mr-${uid}`
  const markLiftId = `arko-ml-${uid}`
  const heelOccId = `arko-ho-${uid}`
  const crownOccId = `arko-co-${uid}`
  const tileClipId = `arko-tc-${uid}`
  const markClipId = `arko-mc-${uid}`

  return (
    <svg
      width={size}
      height={size}
      viewBox="100 100 824 824"
      fill="none"
      aria-hidden
      className={className}
    >
      <defs>
        {monochrome ? (
          <>
            <linearGradient
              id={tileSurfId}
              x1="512"
              y1="100"
              x2="512"
              y2="924"
              gradientUnits="userSpaceOnUse"
            >
              <stop offset="0%" stopColor={isDark ? '#28282F' : '#FFFFFF'} />
              <stop offset="100%" stopColor={isDark ? '#1D1D23' : '#F3F3F6'} />
            </linearGradient>
            <linearGradient
              id={wingCrossId}
              x1="748"
              y1="760"
              x2="375"
              y2="545"
              gradientUnits="userSpaceOnUse"
            >
              <stop offset="0%" stopColor={isDark ? '#71717A' : '#A1A1AA'} />
              <stop offset="100%" stopColor={isDark ? '#A1A1AA' : '#71717A'} />
            </linearGradient>
            <linearGradient
              id={rightPillarId}
              x1="520"
              y1="215"
              x2="775"
              y2="790"
              gradientUnits="userSpaceOnUse"
            >
              <stop offset="0%" stopColor={isDark ? '#D4D4D8' : '#52525B'} />
              <stop offset="100%" stopColor={isDark ? '#A1A1AA' : '#3F3F46'} />
            </linearGradient>
            <linearGradient
              id={leftRibbonId}
              x1="238"
              y1="794"
              x2="648"
              y2="204"
              gradientUnits="userSpaceOnUse"
            >
              <stop offset="0%" stopColor={isDark ? '#E4E4E7' : '#3F3F46'} />
              <stop offset="100%" stopColor={isDark ? '#FFFFFF' : '#18181B'} />
            </linearGradient>
          </>
        ) : (
          <>
            <linearGradient
              id={tileSurfId}
              x1="210"
              y1="910"
              x2="814"
              y2="114"
              gradientUnits="userSpaceOnUse"
            >
              <stop offset="0%" stopColor="#29248F" />
              <stop offset="44%" stopColor="#4B44E2" />
              <stop offset="80%" stopColor="#6B53FF" />
              <stop offset="100%" stopColor="#9668FF" />
            </linearGradient>
            <radialGradient
              id={tileZenithId}
              cx="500"
              cy="128"
              r="620"
              gradientUnits="userSpaceOnUse"
            >
              <stop offset="0%" stopColor="#E0E7FF" stopOpacity="0.52" />
              <stop offset="52%" stopColor="#818CF8" stopOpacity="0.14" />
              <stop offset="100%" stopColor="#312E81" stopOpacity="0" />
            </radialGradient>
            <radialGradient
              id={tileOrchidId}
              cx="848"
              cy="172"
              r="470"
              gradientUnits="userSpaceOnUse"
            >
              <stop offset="0%" stopColor="#F472B6" stopOpacity="0.28" />
              <stop offset="100%" stopColor="#7C3AED" stopOpacity="0" />
            </radialGradient>
            <linearGradient
              id={tileBevelId}
              x1="512"
              y1="100"
              x2="512"
              y2="924"
              gradientUnits="userSpaceOnUse"
            >
              <stop offset="0%" stopColor="#FFFFFF" stopOpacity="0.62" />
              <stop offset="45%" stopColor="#C7D2FE" stopOpacity="0.22" />
              <stop offset="100%" stopColor="#17124A" stopOpacity="0.36" />
            </linearGradient>

            <linearGradient
              id={wingCrossId}
              x1="748"
              y1="760"
              x2="375"
              y2="545"
              gradientUnits="userSpaceOnUse"
            >
              <stop offset="0%" stopColor="#A5B4FC" />
              <stop offset="52%" stopColor="#C7D2FE" />
              <stop offset="100%" stopColor="#E0F2FE" />
            </linearGradient>
            <linearGradient
              id={rightPillarId}
              x1="520"
              y1="215"
              x2="775"
              y2="790"
              gradientUnits="userSpaceOnUse"
            >
              <stop offset="0%" stopColor="#F1F5FF" />
              <stop offset="54%" stopColor="#DAE3FF" />
              <stop offset="100%" stopColor="#B8C7FF" />
            </linearGradient>
            <linearGradient
              id={leftRibbonId}
              x1="238"
              y1="794"
              x2="648"
              y2="204"
              gradientUnits="userSpaceOnUse"
            >
              <stop offset="0%" stopColor="#E0E7FF" />
              <stop offset="36%" stopColor="#F8FAFC" />
              <stop offset="78%" stopColor="#FFFFFF" />
              <stop offset="100%" stopColor="#FFFFFF" />
            </linearGradient>
            <linearGradient
              id={markRimId}
              x1="512"
              y1="204"
              x2="512"
              y2="794"
              gradientUnits="userSpaceOnUse"
            >
              <stop offset="0%" stopColor="#FFFFFF" stopOpacity="0.92" />
              <stop offset="55%" stopColor="#EEF2FF" stopOpacity="0.48" />
              <stop offset="100%" stopColor="#818CF8" stopOpacity="0.28" />
            </linearGradient>
          </>
        )}

        <filter id={markLiftId} x="-25%" y="-20%" width="150%" height="155%">
          <feDropShadow
            dx="0"
            dy={monochrome ? '16' : '22'}
            stdDeviation={monochrome ? '14' : '18'}
            floodColor={monochrome ? '#000000' : '#140D47'}
            floodOpacity={monochrome ? (isDark ? '0.42' : '0.14') : '0.42'}
          />
          {!monochrome && (
            <feDropShadow
              dx="0"
              dy="5"
              stdDeviation="4.5"
              floodColor="#140D47"
              floodOpacity="0.24"
            />
          )}
        </filter>
        <filter id={heelOccId} x="-30%" y="-30%" width="160%" height="160%">
          <feDropShadow
            dx="-8"
            dy="8"
            stdDeviation="11"
            floodColor={monochrome ? '#000000' : '#1F166E'}
            floodOpacity={monochrome ? '0.26' : '0.34'}
          />
        </filter>
        <filter id={crownOccId} x="-30%" y="-30%" width="160%" height="160%">
          <feDropShadow
            dx="12"
            dy="10"
            stdDeviation="12"
            floodColor={monochrome ? '#000000' : '#1F166E'}
            floodOpacity={monochrome ? (isDark ? '0.38' : '0.24') : '0.38'}
          />
        </filter>

        <clipPath id={tileClipId}>
          <path d={TILE_SQUIRCLE_PATH} />
        </clipPath>
        <clipPath id={markClipId}>
          <path fillRule="evenodd" d={ARKO_MARK_PATH} />
        </clipPath>
      </defs>

      <g clipPath={`url(#${tileClipId})`}>
        <path d={TILE_SQUIRCLE_PATH} fill={`url(#${tileSurfId})`} />
        {!monochrome && (
          <>
            <rect x="100" y="100" width="824" height="824" fill={`url(#${tileZenithId})`} />
            <rect x="100" y="100" width="824" height="824" fill={`url(#${tileOrchidId})`} />
          </>
        )}

        <g filter={`url(#${markLiftId})`}>
          <g clipPath={`url(#${markClipId})`}>
            <rect x="190" y="190" width="650" height="630" fill={`url(#${wingCrossId})`} />

            <g filter={`url(#${heelOccId})`}>
              <path d={RIGHT_PILLAR_POLY} fill={`url(#${rightPillarId})`} />
            </g>
            <path
              d={HEEL_CREASE_PATH}
              stroke="#FFFFFF"
              strokeOpacity={monochrome ? (isDark ? '0.45' : '0.24') : '0.72'}
              strokeWidth="3.2"
              strokeLinecap="round"
            />

            <g filter={`url(#${crownOccId})`}>
              <path d={LEFT_RIBBON_POLY} fill={`url(#${leftRibbonId})`} />
            </g>
            <path
              d={CROWN_CREASE_PATH}
              stroke="#FFFFFF"
              strokeOpacity={monochrome ? (isDark ? '0.62' : '0.32') : '0.95'}
              strokeWidth="3.8"
              strokeLinecap="round"
            />

            <path
              fillRule="evenodd"
              d={ARKO_MARK_PATH}
              stroke={monochrome ? '#FFFFFF' : `url(#${markRimId})`}
              strokeOpacity={monochrome ? (isDark ? '0.36' : '0.20') : undefined}
              strokeWidth="4.5"
            />
          </g>
        </g>

        {monochrome ? (
          <path
            d={TILE_SQUIRCLE_PATH}
            stroke={isDark ? '#FFFFFF' : '#000000'}
            strokeOpacity={isDark ? '0.11' : '0.08'}
            strokeWidth="6"
          />
        ) : (
          <path d={TILE_SQUIRCLE_PATH} stroke={`url(#${tileBevelId})`} strokeWidth="5" />
        )}
      </g>
    </svg>
  )
}
