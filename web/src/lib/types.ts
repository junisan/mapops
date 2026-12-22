export const SERVICES = ['nominatim', 'photon', 'ors'] as const
export type Service = (typeof SERVICES)[number]
export type Geocoder = 'nominatim' | 'photon'

export const SERVICE_NAMES: Record<Service, string> = {
  nominatim: 'Nominatim',
  photon: 'Photon',
  ors: 'openrouteservice',
}

/** Always named fields: the APIs disagree on the order, this type does not. */
export interface Point {
  lat: number
  lon: number
}

/** south, west, north, east */
export type Bounds = [number, number, number, number]
