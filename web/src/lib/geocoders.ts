import { toPoint } from './geo.ts'
import { query } from './http.ts'
import type { Bounds, Geocoder, Point } from './types.ts'

/** A place, whichever geocoder it comes from. All its text is untrusted. */
export interface Hit extends Point {
  name: string
  detail: string
  /** OSM tag: "amenity=pharmacy" */
  kind: string
  bounds: Bounds | null
  osm: { type: 'node' | 'way' | 'relation'; id: number } | null
}

type Dict = Record<string, unknown>
const dict = (value: unknown): Dict => (typeof value === 'object' && value !== null ? (value as Dict) : {})
const text = (value: unknown): string => (typeof value === 'string' || typeof value === 'number' ? String(value) : '')

function osmRef(type: unknown, id: unknown): Hit['osm'] {
  const kind = ({ n: 'node', w: 'way', r: 'relation' } as const)[text(type).charAt(0).toLowerCase()]
  return kind && typeof id === 'number' && Number.isSafeInteger(id) && id > 0 ? { type: kind, id } : null
}

function toBounds(south: unknown, west: unknown, north: unknown, east: unknown): Bounds | null {
  const [low, high] = [toPoint(south, west), toPoint(north, east)]
  return low && high ? [low.lat, low.lon, high.lat, high.lon] : null
}

const unique = (parts: string[]) => [...new Set(parts.filter(Boolean))].join(', ')
const tag = (key: unknown, value: unknown) => [text(key), text(value)].filter(Boolean).join('=')

export function parsePhoton(data: unknown): Hit[] {
  const { features } = dict(data)
  return (Array.isArray(features) ? features : []).flatMap((feature: unknown) => {
    const { geometry, properties } = dict(feature)
    const { coordinates } = dict(geometry)
    const p = dict(properties)
    // GeoJSON: longitude first
    const point = Array.isArray(coordinates) ? toPoint(coordinates[1], coordinates[0]) : null
    if (!point) return []
    const street = [text(p.street), text(p.housenumber)].filter(Boolean).join(' ')
    const area = [text(p.district), text(p.city), text(p.county), text(p.state), text(p.country)]
    const name = text(p.name) || street || unique(area).split(', ')[0] || ''
    // extent: west, north, east, south
    const e = Array.isArray(p.extent) ? p.extent : []
    return [{
      ...point,
      name,
      detail: unique([street, text(p.postcode), ...area].filter((part) => part !== name)),
      kind: tag(p.osm_key, p.osm_value),
      bounds: toBounds(e[3], e[0], e[1], e[2]),
      osm: osmRef(p.osm_type, p.osm_id),
    }]
  })
}

function parseNominatimPlace(data: unknown): Hit[] {
  const p = dict(data)
  const point = toPoint(p.lat, p.lon)
  if (!point) return []
  const full = text(p.display_name)
  const name = text(p.name) || full.split(', ')[0] || ''
  // boundingbox: south, north, west, east
  const b = Array.isArray(p.boundingbox) ? p.boundingbox : []
  return [{
    ...point,
    name,
    detail: full.startsWith(`${name}, `) ? full.slice(name.length + 2) : full === name ? '' : full,
    kind: tag(p.category ?? p.class, p.type),
    bounds: toBounds(b[0], b[2], b[1], b[3]),
    osm: osmRef(p.osm_type, p.osm_id),
  }]
}

/** A list from search, a single object from reverse. */
export function parseNominatim(data: unknown): Hit[] {
  return Array.isArray(data) ? data.flatMap(parseNominatimPlace) : parseNominatimPlace(data)
}

export const parseHits = (engine: Geocoder, data: unknown): Hit[] =>
  engine === 'photon' ? parsePhoton(data) : parseNominatim(data)

export interface Near extends Point {
  zoom: number
  bounds: Bounds
}

const round = (value: number) => Number(value.toFixed(4))

/** `near` only changes the order: neither engine leaves out places elsewhere. */
export function searchUrl(engine: Geocoder, prefix: string, q: string, near: Near | null): string {
  if (engine === 'photon') {
    return `${prefix}/api${query({
      q,
      limit: 8,
      lat: near ? round(near.lat) : undefined,
      lon: near ? round(near.lon) : undefined,
      // Zoomed in, only the closest streets would count as near
      zoom: near ? Math.min(12, Math.round(near.zoom)) : undefined,
    })}`
  }
  // viewbox: west, south, east, north
  const viewbox = near ? [near.bounds[1], near.bounds[0], near.bounds[3], near.bounds[2]].map(round).join(',') : undefined
  return `${prefix}/search${query({ q, format: 'jsonv2', limit: 8, viewbox })}`
}

export function reverseUrl(engine: Geocoder, prefix: string, { lat, lon }: Point, zoom: number): string {
  const at = { lat: Number(lat.toFixed(6)), lon: Number(lon.toFixed(6)) }
  return engine === 'photon'
    ? `${prefix}/reverse${query(at)}`
    : // Zoomed out, a tap means the town and not the nearest door
      `${prefix}/reverse${query({ ...at, format: 'jsonv2', zoom: Math.min(18, Math.max(3, Math.round(zoom) + 1)) })}`
}
