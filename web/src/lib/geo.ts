import type { Bounds, Point } from './types.ts'

export function isPoint(lat: unknown, lon: unknown): boolean {
  return (
    typeof lat === 'number' && typeof lon === 'number' &&
    Number.isFinite(lat) && Number.isFinite(lon) &&
    Math.abs(lat) <= 90 && Math.abs(lon) <= 180
  )
}

/** Numbers, or text holding one (Nominatim sends coordinates as strings). */
export function toPoint(lat: unknown, lon: unknown): Point | null {
  const number = (value: unknown) =>
    typeof value === 'string' && value.trim() !== '' ? Number(value) : value
  const [y, x] = [number(lat), number(lon)]
  return isPoint(y, x) ? { lat: y as number, lon: x as number } : null
}

const round = (value: number) => Number(value.toFixed(6))

/** GeoJSON and ORS want [lon, lat]. */
export function toLonLat(point: Point): [number, number] {
  return [round(point.lon), round(point.lat)]
}

export function fromLonLat(position: unknown): Point | null {
  return Array.isArray(position) ? toPoint(position[1], position[0]) : null
}

/** What people read, and what map applications accept when pasted: lat, lon. */
export function formatPoint(point: Point): string {
  return `${point.lat.toFixed(5)}, ${point.lon.toFixed(5)}`
}

/** "42.5063, 1.5218", as people write it: latitude first. */
export function parsePoint(text: string): Point | null {
  const match = /^\s*([+-]?\d{1,2}(?:\.\d+)?)\s*[,;\s]\s*([+-]?\d{1,3}(?:\.\d+)?)\s*$/.exec(text)
  // Whole numbers could be anything ("10 20"): at least one decimal is needed
  return match && text.includes('.') ? toPoint(match[1], match[2]) : null
}

/** A GeoJSON line. Positions that make no sense are left out. */
export function lineFromGeoJson(coordinates: unknown): Point[] {
  return Array.isArray(coordinates)
    ? coordinates.map(fromLonLat).filter((point) => point !== null)
    : []
}

/** The rings of a Polygon or a MultiPolygon, one list of rings per polygon. */
export function polygonsFromGeoJson(geometry: unknown): Point[][][] {
  const { type, coordinates } = (geometry ?? {}) as { type?: unknown; coordinates?: unknown }
  if (!Array.isArray(coordinates)) return []
  const polygons = type === 'Polygon' ? [coordinates] : type === 'MultiPolygon' ? coordinates : []
  return polygons
    .map((rings: unknown) =>
      Array.isArray(rings) ? rings.map(lineFromGeoJson).filter((ring) => ring.length > 2) : [],
    )
    .filter((rings) => rings.length > 0)
}

export function boundsOf(points: Point[]): Bounds | null {
  if (!points.length) return null
  let [south, west, north, east] = [90, 180, -90, -180]
  for (const { lat, lon } of points) {
    south = Math.min(south, lat)
    north = Math.max(north, lat)
    west = Math.min(west, lon)
    east = Math.max(east, lon)
  }
  return [south, west, north, east]
}

/** Metres in a straight line. */
export function distance(a: Point, b: Point): number {
  const rad = Math.PI / 180
  const h =
    Math.sin(((b.lat - a.lat) * rad) / 2) ** 2 +
    Math.cos(a.lat * rad) * Math.cos(b.lat * rad) * Math.sin(((b.lon - a.lon) * rad) / 2) ** 2
  return 2 * 6_371_000 * Math.asin(Math.min(1, Math.sqrt(h)))
}
