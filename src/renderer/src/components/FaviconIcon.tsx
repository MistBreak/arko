import React, { useState } from 'react'
import { Globe, MessageSquare } from 'lucide-react'
import { isChatTabUrl, NEW_TAB_URL } from '@shared/constants'

interface Props {
  url?: string
  favicon?: string
  size?: number
  className?: string
}

export const FaviconIcon: React.FC<Props> = React.memo(
  ({ url, favicon, size = 14, className = '' }) => {
    const [failedSrc, setFailedSrc] = useState<string | null>(null)
    const failed = Boolean(favicon && failedSrc === favicon)

    if (!url || url === NEW_TAB_URL) {
      return (
        <span
          style={{ width: size, height: size }}
          className={`inline-flex items-center justify-center shrink-0 opacity-65 ${className}`}
        >
          <svg width={size} height={size} viewBox="0 0 16 16" fill="none" aria-hidden>
            <path
              d="M2.65 12.6L3.42 8.15a4.65 4.65 0 0 1 9.16 0l.77 4.45c.1.6-.22 1-.82 1h-1.15c-.45 0-.75-.26-.81-.7l-.42-3.35a2.2 2.2 0 0 0-4.3 0l-.42 3.35c-.06.44-.36.7-.81.7H3.47c-.6 0-.92-.4-.82-1Z"
              fill="currentColor"
              fillOpacity="0.48"
            />
            <path
              d="M2.65 12.6L3.42 8.15A4.65 4.65 0 0 1 11.62 5.2C10.45 5.45 9.38 6.28 8.65 7.45A2.2 2.2 0 0 0 5.85 9.55l-.42 3.35c-.06.44-.36.7-.81.7H3.47c-.6 0-.92-.4-.82-1Z"
              fill="currentColor"
              fillOpacity="0.88"
            />
          </svg>
        </span>
      )
    }

    if (isChatTabUrl(url)) {
      return <MessageSquare size={size} className={`opacity-65 shrink-0 ${className}`} />
    }

    if (favicon && !failed) {
      return (
        <img
          src={favicon}
          alt=""
          width={size}
          height={size}
          onError={() => setFailedSrc(favicon)}
          className={`rounded-[3.5px] object-contain shrink-0 ${className}`}
        />
      )
    }

    return <Globe size={size} className={`opacity-55 shrink-0 ${className}`} />
  }
)
