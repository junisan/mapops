import { boundsOf, fromLonLat, lineFromGeoJson, polygonsFromGeoJson, toLonLat } from './geo.ts'
import type { Bounds, Point } from './types.ts'

type Dict = Record<string, unknown>
const dict = (value: unknown): Dict => (typeof value === 'object' && value !== null ? (value as Dict) : {})
const list = (value: unknown): unknown[] => (Array.isArray(value) ? value : [])
const number = (value: unknown): number | null => (typeof value === 'number' && Number.isFinite(value) ? value : null)

export interface Profile {
  name: string
  /** Metres; null when ORS does not say */
  maxDistance: number | null
  maxPoints: number | null
}

export interface OrsStatus {
  version: string
  osmDate: string
  profiles: Profile[]
  languages: string[]
}

/** Our nginx example only lets through these characters in a profile name. */
const isProfileName = (name: string) => /^[A-Za-z0-9_-]+$/.test(name)

export function parseStatus(data: unknown): OrsStatus {
  const status = dict(data)
  const engine = dict(status.engine)
  return {
    version: String(engine.version ?? ''),
    osmDate: String(engine.osm_date ?? ''),
    languages: list(status.languages).filter((language) => typeof language === 'string'),
    profiles: Object.entries(dict(status.profiles))
      .filter(([name]) => isProfileName(name))
      .map(([name, profile]) => {
        const limits = dict(dict(profile).limits)
        return { name, maxDistance: number(limits.maximum_distance), maxPoints: number(limits.maximum_waypoints) }
      }),
  }
}

/** The first language of the browser that ORS can give instructions in. */
export function pickLanguage(wanted: readonly string[], available: string[]): string {
  for (const language of wanted) {
    const tag = language.toLowerCase()
    for (const candidate of [tag, tag.split('-')[0]!]) if (available.includes(candidate)) return candidate
  }
  return 'en'
}

export const PREFERENCES = ['recommended', 'fastest', 'shortest'] as const
export type Preference = (typeof PREFERENCES)[number]

export function directionsBody(points: Point[], preference: Preference, language: string): string {
  return JSON.stringify({ coordinates: points.map(toLonLat), preference, language })
}

export interface Step {
  text: string
  distance: number
  duration: number
  /** ORS manoeuvre, 0 to 13 */
  type: number
  at: Point | null
}

export interface Leg {
  distance: number
  duration: number
  steps: Step[]
}

export interface Route {
  distance: number
  duration: number
  line: Point[]
  bounds: Bounds | null
  legs: Leg[]
  warnings: string[]
}

/** The answer of /directions/<profile>/geojson. null: it brings no route. */
export function parseRoute(data: unknown): Route | null {
  const feature = dict(list(dict(data).features)[0])
  const properties = dict(feature.properties)
  const coordinates = list(dict(feature.geometry).coordinates)
  const line = lineFromGeoJson(coordinates)
  if (line.length < 2) return null
  const summary = dict(properties.summary)
  return {
    // ORS leaves out both when they are 0: start and end on the same spot
    distance: number(summary.distance) ?? 0,
    duration: number(summary.duration) ?? 0,
    line,
    bounds: boundsOf(line),
    warnings: list(properties.warnings).map((warning) => String(dict(warning).message ?? '')).filter(Boolean),
    legs: list(properties.segments).map((segment) => {
      const { distance, duration, steps } = dict(segment)
      return {
        distance: number(distance) ?? 0,
        duration: number(duration) ?? 0,
        steps: list(steps).map((value) => {
          const step = dict(value)
          return {
            text: String(step.instruction ?? ''),
            distance: number(step.distance) ?? 0,
            duration: number(step.duration) ?? 0,
            type: number(step.type) ?? 6,
            at: fromLonLat(coordinates[number(list(step.way_points)[0]) ?? -1]),
          }
        }),
      }
    }),
  }
}

export type RangeType = 'time' | 'distance'

/** `range` in seconds or metres; `rings` splits it into equal parts. */
export function isochronesBody(point: Point, type: RangeType, range: number, rings: number): string {
  return JSON.stringify({
    locations: [toLonLat(point)],
    range_type: type,
    range: [range],
    ...(rings > 1 ? { interval: range / rings } : {}),
  })
}

export interface Isochrone {
  value: number
  polygons: Point[][][]
}

/** The largest first, so that the small ones are drawn on top. */
export function parseIsochrones(data: unknown): Isochrone[] {
  return list(dict(data).features)
    .map((feature) => ({
      value: number(dict(dict(feature).properties).value) ?? 0,
      polygons: polygonsFromGeoJson(dict(feature).geometry),
    }))
    .filter(({ polygons }) => polygons.length > 0)
    .sort((a, b) => b.value - a.value)
}

export function matrixBody(points: Point[]): string {
  return JSON.stringify({ locations: points.map(toLonLat), metrics: ['distance', 'duration'] })
}

export interface Matrix {
  /** [from][to]; null: there is no way between them */
  distances: (number | null)[][]
  durations: (number | null)[][]
}

export function parseMatrix(data: unknown): Matrix | null {
  const table = (value: unknown) => list(value).map((row) => list(row).map(number))
  const { distances, durations } = dict(data)
  const matrix = { distances: table(distances), durations: table(durations) }
  return matrix.distances.length || matrix.durations.length ? matrix : null
}

/** The position in the request of the point that ORS complains about. */
export function pointInError(detail: string | null): number | null {
  const match = /(?:specified coordinate|point\(s\) \[)\s*(\d+)/.exec(detail ?? '')
  return match ? Number(match[1]) : null
}
