import assert from 'node:assert/strict'
import { test } from 'node:test'
import { boundsOf, distance, fromLonLat, lineFromGeoJson, parsePoint, polygonsFromGeoJson, toLonLat, toPoint } from './geo.ts'

const madrid = { lat: 40.4168, lon: -3.7038 }

test('ORS and GeoJSON get longitude first', () => {
  assert.deepEqual(toLonLat(madrid), [-3.7038, 40.4168])
  assert.deepEqual(fromLonLat([-3.7038, 40.4168, 667]), madrid)
})

test('people write latitude first', () => {
  assert.deepEqual(parsePoint(' 40.4168, -3.7038 '), madrid)
  assert.deepEqual(parsePoint('40.4168 -3.7038'), madrid)
  for (const text of ['10 20', 'Calle 1.5, 3', '95.1, 3', '40.1', '1.5, 200.1', '']) assert.equal(parsePoint(text), null, text)
})

test('coordinates that are not numbers in range are refused', () => {
  assert.deepEqual(toPoint('42.5', '1.5'), { lat: 42.5, lon: 1.5 })
  for (const [lat, lon] of [['', '1'], [null, 1], [NaN, 1], [91, 0], [0, 181], ['x', 0], [undefined, undefined]]) {
    assert.equal(toPoint(lat, lon), null)
  }
})

test('lines and polygons survive wrong data', () => {
  assert.deepEqual(lineFromGeoJson([[1, 42], ['x', 1], null, [2, 43]]), [{ lat: 42, lon: 1 }, { lat: 43, lon: 2 }])
  assert.deepEqual(lineFromGeoJson(undefined), [])
  const ring = [[1, 42], [2, 42], [2, 43], [1, 42]]
  assert.equal(polygonsFromGeoJson({ type: 'Polygon', coordinates: [ring, ring] })[0]!.length, 2)
  assert.equal(polygonsFromGeoJson({ type: 'MultiPolygon', coordinates: [[ring], [ring]] }).length, 2)
  assert.deepEqual(polygonsFromGeoJson({ type: 'Point', coordinates: [1, 2] }), [])
  assert.deepEqual(polygonsFromGeoJson(null), [])
})

test('bounds and distance', () => {
  assert.deepEqual(boundsOf([madrid, { lat: 42, lon: 1 }]), [40.4168, -3.7038, 42, 1])
  assert.equal(boundsOf([]), null)
  assert.ok(Math.abs(distance({ lat: 0, lon: 0 }, { lat: 0, lon: 1 }) - 111_195) < 10)
})
