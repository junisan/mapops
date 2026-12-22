import { isPoint } from './geo.ts'
import type { Point } from './types.ts'

/** All that stays in the browser: last map view, geocoder and profile. */
export interface Saved {
  view: (Point & { zoom: number }) | null
  engine: 'photon' | 'nominatim' | 'compare'
  profile: string | null
}

const KEY = 'mapops-web'

export function parseSaved(text: string | null): Saved {
  const saved: Saved = { view: null, engine: 'photon', profile: null }
  let value: unknown
  try {
    value = JSON.parse(text ?? '')
  } catch {
    return saved
  }
  const { view, engine, profile } = (value ?? {}) as Record<string, unknown>
  const { lat, lon, zoom } = (view ?? {}) as Record<string, unknown>
  if (isPoint(lat, lon) && typeof zoom === 'number' && zoom >= 0 && zoom <= 22) {
    saved.view = { lat: lat as number, lon: lon as number, zoom }
  }
  if (engine === 'photon' || engine === 'nominatim' || engine === 'compare') saved.engine = engine
  if (typeof profile === 'string' && /^[A-Za-z0-9_-]{1,60}$/.test(profile)) saved.profile = profile
  return saved
}

// Storage may be blocked or full: the app works the same without it
export function load(): Saved {
  try {
    return parseSaved(localStorage.getItem(KEY))
  } catch {
    return parseSaved(null)
  }
}

export function save(saved: Saved): void {
  try {
    localStorage.setItem(KEY, JSON.stringify(saved))
  } catch {}
}
