import assert from 'node:assert/strict'
import { test } from 'node:test'
import { parseAddress } from './address.ts'
import { DEFAULTS } from './config.ts'
import { parseNominatim, parsePhoton, searchUrl } from './geocoders.ts'
import { acceptLanguage } from './http.ts'
import { withLimit } from './limit.ts'
import { formatJson } from './json.ts'
import { directionsBody, isochronesBody, parseMatrix, parseRoute, parseStatus, pickLanguage, pointInError } from './ors.ts'
import { parseSaved } from './storage.ts'

test('Photon: longitude first, extent as west, north, east, south', () => {
  const [hit] = parsePhoton({
    features: [
      { geometry: { coordinates: [1.5032, 42.4979] }, properties: { name: 'Andorra la Vella', country: 'Andorra', osm_type: 'R', osm_id: 2804753, osm_key: 'boundary', osm_value: 'administrative', extent: [1.46, 42.52, 1.54, 42.47] } },
      { geometry: null, properties: null },
    ],
  })
  assert.deepEqual(hit, {
    lat: 42.4979, lon: 1.5032, name: 'Andorra la Vella', detail: 'Andorra', kind: 'boundary=administrative',
    bounds: [42.47, 1.46, 42.52, 1.54], osm: { type: 'relation', id: 2804753 },
  })
})

test('Nominatim: text coordinates, boundingbox as south, north, west, east', () => {
  const place = { lat: '42.5536', lon: '1.5906', name: 'Meritxell', display_name: 'Meritxell, Canillo, Andorra', category: 'place', type: 'village', osm_type: 'node', osm_id: 64954601, boundingbox: ['42.53', '42.57', '1.57', '1.61'] }
  assert.deepEqual(parseNominatim([place]), [{
    lat: 42.5536, lon: 1.5906, name: 'Meritxell', detail: 'Canillo, Andorra', kind: 'place=village',
    bounds: [42.53, 1.57, 42.57, 1.61], osm: { type: 'node', id: 64954601 },
  }])
  assert.equal(parseNominatim(place).length, 1)
  assert.deepEqual(parseNominatim({ error: 'Unable to geocode' }), [])
})

test('Nominatim wants the viewbox as west, south, east, north', () => {
  const near = { lat: 42.5, lon: 1.5, zoom: 12, bounds: [42, 1, 43, 2] as [number, number, number, number] }
  const params = new URL(searchUrl('nominatim', '/n', 'a&b=c #1', near), 'https://x.example').searchParams
  assert.equal(params.get('viewbox'), '1,42,2,43')
  assert.equal(params.get('q'), 'a&b=c #1')
})

test('ORS bodies', () => {
  const [a, b] = [{ lat: 42.5, lon: 1.5 }, { lat: 42.6, lon: 1.6 }]
  assert.deepEqual(JSON.parse(directionsBody([a, b], 'fastest', 'es')), { coordinates: [[1.5, 42.5], [1.6, 42.6]], preference: 'fastest', language: 'es' })
  assert.equal('interval' in JSON.parse(isochronesBody(a, 'time', 600, 1)), false)
  assert.equal(JSON.parse(isochronesBody(a, 'time', 600, 3)).interval, 200)
})

test('ORS answers', () => {
  const route = parseRoute({
    features: [{
      geometry: { coordinates: [[1.5, 42.5], [1.6, 42.6]] },
      properties: { summary: {}, segments: [{ distance: 5, duration: 6, steps: [{ instruction: 'Go', way_points: [1, 1] }, { way_points: null }] }] },
    }],
  })
  assert.equal(route?.distance, 0)
  assert.deepEqual(route?.legs[0]!.steps.map(({ at }) => at), [{ lat: 42.6, lon: 1.6 }, null])
  assert.equal(parseRoute({ features: [] }), null)
  assert.equal(parseRoute(undefined), null)
  assert.deepEqual(parseMatrix({ distances: [[0, null]], durations: [[0, null]] })?.distances, [[0, null]])
  assert.equal(parseMatrix('no'), null)
})

test('ORS status: profiles with their limits, and no strange names', () => {
  const { profiles } = parseStatus({ profiles: { 'driving-car': { limits: { maximum_distance: 100000, maximum_waypoints: 50 } }, my_bike2: {}, '../export': {} } })
  assert.deepEqual(profiles, [
    { name: 'driving-car', maxDistance: 100000, maxPoints: 50 },
    { name: 'my_bike2', maxDistance: null, maxPoints: null },
  ])
  assert.deepEqual(parseStatus(null).profiles, [])
})

test('which point ORS complains about', () => {
  assert.equal(pointInError('Could not find routable point within a radius of 400.0 meters of specified coordinate 1: 1.9 42.5.'), 1)
  assert.equal(pointInError('Source point(s) [2] out of bounds: 42.51,1.9.'), 2)
  assert.equal(pointInError(null), null)
})

test('languages', () => {
  assert.equal(pickLanguage(['ca-ES', 'es-MX'], ['en', 'es', 'es-es']), 'es')
  assert.equal(pickLanguage(['xx'], ['de']), 'en')
  assert.equal(acceptLanguage(['es-ES', 'en', 'x\r\ny']), 'es-ES,en;q=0.9')
})

test('requests by hand cannot leave the three services', () => {
  const parse = (text: string) => parseAddress(text, 'https://mapops.example.com', DEFAULTS.api)
  assert.deepEqual(parse('/ors/v2/status?a=1#x'), { service: 'ors', url: '/ors/v2/status?a=1' })
  assert.deepEqual(parse('https://mapops.example.com/photon/api?q=a'), { service: 'photon', url: '/photon/api?q=a' })
  for (const bad of ['https://evil.example/ors/x', '//evil.example/ors/', '/ors/../admin', '/ors/%2e%2e/admin', '/orsx/', 'javascript:1', '\\\\evil.example/ors/', '', '/ors/..%2fadmin', '/ors/x/..%2F..%2f..%5cadmin', '/ors/%2e%2e%2fadmin', '/ors/..%252fadmin', '/ors/..;/admin', '/ors/%zz']) {
    assert.equal(parse(bad), null, bad)
  }
  assert.equal(parse('/nominatim/search?q=a%2F..%2Fb')?.url, '/nominatim/search?q=a%2F..%2Fb')
  assert.equal(parse('/photon/a..b/x%2Fy')?.service, 'photon')
  // With an API at the root, a path like this one would be another site
  const root = { ...DEFAULTS.api, photon: '' }
  assert.equal(parseAddress('/.//evil.example/api', 'https://mapops.example.com', root), null)
  assert.equal(parseAddress('/api?q=a', 'https://mapops.example.com', root)?.service, 'photon')
})

test('JSON: lists of numbers on one line, and the text untouched', () => {
  assert.equal(formatJson('{"a":[[1.5,-2e-7],[null,3]],"b":[],"c":["[1,2]"]}'), `{
  "a": [
    [1.5, -2e-7],
    [null, 3]
  ],
  "b": [],
  "c": [
    "[1,2]"
  ]
}`)
  const odd = JSON.stringify({ text: '[\n 1,\n 2\n]' })
  assert.deepEqual(JSON.parse(formatJson(odd)), JSON.parse(odd))
  assert.equal(formatJson('<html>'), '<html>')
  const value = { a: {}, b: [{}, []], 'c"': [true, 1, null, 'x'], __proto__x: -0.5 }
  assert.deepEqual(JSON.parse(formatJson(JSON.stringify(value))), value)
  const deep = '['.repeat(50_000) + ']'.repeat(50_000)
  assert.equal(formatJson(deep), deep)
})

test('JSON: long lists of negative numbers take no time', () => {
  const list = Array.from({ length: 50_000 }, (_, index) => -index - 0.123456)
  const started = performance.now()
  assert.equal(formatJson(JSON.stringify([...list, 'x'])).split('\n').length, 50_003)
  assert.equal(formatJson(JSON.stringify(list)).split('\n').length, 1)
  assert.ok(performance.now() - started < 1000)
})

test('a time limit, that also follows the signal of the caller', async () => {
  const late = withLimit(0.01)
  await new Promise((resolve) => late.signal.addEventListener('abort', resolve))
  assert.equal(late.expired, true)
  const caller = new AbortController()
  const limit = withLimit(60, caller.signal)
  caller.abort()
  assert.deepEqual([limit.signal.aborted, limit.expired], [true, false])
  limit.clear()
  const already = withLimit(60, caller.signal)
  assert.equal(already.signal.aborted, true)
  already.clear()
})

test('what comes from the storage is checked', () => {
  const empty = { view: null, engine: 'photon', profile: null }
  for (const text of [null, '', '{', 'null', '[]', '{"view":{"lat":"1","lon":2,"zoom":3},"engine":"x","profile":"../a"}']) assert.deepEqual(parseSaved(text), empty)
})
