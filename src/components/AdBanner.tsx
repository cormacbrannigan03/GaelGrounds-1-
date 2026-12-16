import { useEffect, useRef, useState } from 'react'

declare global {
  interface Window {
    adsbygoogle?: unknown[]
  }
}

// AdSense display unit "1" (728x90). The loader script is in index.html.
// Fixed 728px wide, so it only renders where it fits (tablet/desktop) --
// on phones it would overflow the page.
const AD_CLIENT = 'ca-pub-9676786622570370'
const AD_SLOT = '6830126365'
const WIDE_QUERY = '(min-width: 760px)'

export default function AdBanner() {
  const insRef = useRef<HTMLModElement>(null)
  const [wide, setWide] = useState(() => typeof window !== 'undefined' && window.matchMedia(WIDE_QUERY).matches)

  useEffect(() => {
    const mq = window.matchMedia(WIDE_QUERY)
    const onChange = () => setWide(mq.matches)
    mq.addEventListener('change', onChange)
    return () => mq.removeEventListener('change', onChange)
  }, [])

  useEffect(() => {
    const ins = insRef.current
    // AdSense marks a filled slot with data-adsbygoogle-status; never push twice.
    if (!wide || !ins || ins.getAttribute('data-adsbygoogle-status')) return
    try {
      ;(window.adsbygoogle = window.adsbygoogle || []).push({})
    } catch {
      // Ad blockers or an unapproved site -- the page works the same without the ad.
    }
  }, [wide])

  if (!wide) return null

  return (
    <div className="ad-banner" aria-label="Advertisement">
      <span className="ad-banner-label">Advertisement</span>
      <ins
        ref={insRef}
        className="adsbygoogle"
        style={{ display: 'inline-block', width: 728, height: 90 }}
        data-ad-client={AD_CLIENT}
        data-ad-slot={AD_SLOT}
      />
    </div>
  )
}
