import { isPoint } from './geo.ts'
import { SERVICES, type Point, type Service } from './types.ts'

export interface Tiles {
  url: string
  attribution: string
  attributionUrl: string | null
  maxZoom: number
}

export interface Config {
  api: Record<Service, string>
  /** null: no background map, and no request to any tile server */
  tiles: Tiles | null
  view: (Point & { zoom: number }) | null
}

export const DEFAULTS: Config = {
  api: { ors: '/ors', nominatim: '/nominatim', photon: '/photon' },
  tiles: {
    url: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
    attribution: '© OpenStreetMap contributors',
    attributionUrl: 'https://www.openstreetmap.org/copyright',
    maxZoom: 19,
  },
  view: null,
}

/** When config.json cannot be read, nobody knows whether it had no tiles on purpose: none. */
export const UNREADABLE: Config = { ...DEFAULTS, tiles: null }

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === 'object' && value !== null && !Array.isArray(value)

/** A path of this same site: "/ors", "/geo/ors" or "" (the root). */
export function parsePrefix(value: unknown): string | null {
  if (typeof value !== 'string') return null
  const prefix = value.replace(/\/$/, '')
  if (!/^(\/[A-Za-z0-9._~-]+)*$/.test(prefix)) return null
  return prefix.split('/').some((part) => part === '.' || part === '..') ? null : prefix
}

/** https anywhere, or a path of this site. Leaflet fails with a {name} it does not know. */
export function parseTileUrl(value: unknown, origin: string): string | null {
  if (typeof value !== 'string') return null
  if (!['{z}', '{x}', '{y}'].every((part) => value.includes(part))) return null
  if (/[{}]/.test(value.replace(/\{[zxysr]\}/g, ''))) return null
  try {
    const url = new URL(value.replace(/\{r\}/g, '').replace(/\{[a-z]\}/g, '0'), origin)
    return url.protocol === 'https:' || url.origin === origin ? value : null
  } catch {
    return null
  }
}

function parseLink(value: unknown): string | null {
  try {
    return typeof value === 'string' && new URL(value).protocol === 'https:' ? value : null
  } catch {
    return null
  }
}

/**
 * Reads config.json. What is missing takes its default; what is wrong too, and
 * its name goes to `problems`, so that a typo does not pass unnoticed.
 */
export function parseConfig(value: unknown, origin: string): { config: Config; problems: string[] } {
  const config = structuredClone(DEFAULTS)
  const problems: string[] = []
  if (!isObject(value)) return { config: UNREADABLE, problems: ['config.json'] }

  const { api, tiles, view } = value
  if (isObject(api)) {
    for (const service of SERVICES) {
      if (api[service] === undefined) continue
      const prefix = parsePrefix(api[service])
      if (prefix === null) problems.push(`api.${service}`)
      else config.api[service] = prefix
    }
  } else if (api !== undefined) problems.push('api')

  if (tiles === null || tiles === false) config.tiles = null
  else if (isObject(tiles)) {
    const url = tiles.url === undefined ? DEFAULTS.tiles!.url : parseTileUrl(tiles.url, origin)
    if (url === null) {
      // Somebody who changed the server did not want the default one: use none
      problems.push('tiles.url')
      config.tiles = null
    } else {
      const zoom = tiles.maxZoom
      const zoomOk = typeof zoom === 'number' && Number.isInteger(zoom) && zoom >= 1 && zoom <= 22
      if (zoom !== undefined && !zoomOk) problems.push('tiles.maxZoom')
      const { attribution, attributionUrl } = tiles
      if (attribution !== undefined && typeof attribution !== 'string') problems.push('tiles.attribution')
      const link = parseLink(attributionUrl)
      if (attributionUrl !== undefined && attributionUrl !== null && !link) problems.push('tiles.attributionUrl')
      config.tiles = {
        url,
        attribution: typeof attribution === 'string' ? attribution.slice(0, 200) : DEFAULTS.tiles!.attribution,
        attributionUrl: attributionUrl === undefined && attribution === undefined ? DEFAULTS.tiles!.attributionUrl : link,
        maxZoom: zoomOk ? zoom : DEFAULTS.tiles!.maxZoom,
      }
    }
  } else if (tiles !== undefined) {
    problems.push('tiles')
    config.tiles = null
  }

  if (isObject(view)) {
    const { lat, lon, zoom } = view
    if (isPoint(lat, lon) && typeof zoom === 'number' && zoom >= 0 && zoom <= 22) {
      config.view = { lat: lat as number, lon: lon as number, zoom }
    } else problems.push('view')
  } else if (view !== undefined && view !== null) problems.push('view')

  return { config, problems }
}
