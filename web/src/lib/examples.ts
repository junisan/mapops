import { toLonLat } from './geo.ts'
import { reverseUrl, searchUrl } from './geocoders.ts'
import { formatJson } from './json.ts'
import { directionsBody, isochronesBody, matrixBody } from './ors.ts'
import type { Point, Service } from './types.ts'

export interface Example {
  name: string
  method: 'GET' | 'POST'
  url: string
  body: string
}

/** Starting points for a request by hand, with coordinates of the current map. */
export function examples(prefix: Record<Service, string>, points: [Point, Point], profile: string): Example[] {
  const [a, b] = points
  const get = (name: string, url: string): Example => ({ name, method: 'GET', url, body: '' })
  const post = (name: string, path: string, body: string): Example => ({
    name, method: 'POST', url: `${prefix.ors}/v2/${path}`, body: formatJson(body),
  })
  const [lon, lat] = toLonLat(a)
  return [
    get('Nominatim: search', searchUrl('nominatim', prefix.nominatim, 'station', null)),
    get('Nominatim: reverse', reverseUrl('nominatim', prefix.nominatim, a, 17)),
    get('Nominatim: status', `${prefix.nominatim}/status?format=json`),
    get('Photon: search', searchUrl('photon', prefix.photon, 'station', null)),
    get('Photon: search by tag', `${prefix.photon}/api?q=restaurant&osm_tag=amenity&lat=${lat}&lon=${lon}&limit=5`),
    get('Photon: reverse', reverseUrl('photon', prefix.photon, a, 17)),
    get('Photon: status', `${prefix.photon}/status`),
    get('ORS: status', `${prefix.ors}/v2/status`),
    post('ORS: directions', `directions/${profile}/geojson`, directionsBody([a, b], 'recommended', 'en')),
    post('ORS: directions as GPX', `directions/${profile}/gpx`, directionsBody([a, b], 'recommended', 'en')),
    post('ORS: isochrones', `isochrones/${profile}`, isochronesBody(a, 'time', 600, 1)),
    post('ORS: matrix', `matrix/${profile}`, matrixBody([a, b])),
    post('ORS: snap', `snap/${profile}`, JSON.stringify({ locations: [toLonLat(a), toLonLat(b)], radius: 300 })),
    post('ORS: match', `match/${profile}`, JSON.stringify({
      key: 'example',
      features: {
        type: 'FeatureCollection',
        features: [{ type: 'Feature', properties: { type: 'point' }, geometry: { type: 'Point', coordinates: toLonLat(a) } }],
      },
    })),
  ]
}
