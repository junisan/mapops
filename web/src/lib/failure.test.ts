import assert from 'node:assert/strict'
import { test } from 'node:test'
import { classify, errorDetail } from './failure.ts'

const kind = (status: number, text: string, json = true) => classify(status, text, json)?.kind ?? null
const HTML = '<html><head><title>Error</title></head></html>'

test('the web server and the service are told apart', () => {
  assert.equal(kind(403, HTML), 'forbidden')
  assert.equal(kind(404, HTML), 'missing')
  assert.equal(kind(429, HTML), 'busy')
  assert.equal(kind(502, HTML), 'down')
  assert.equal(kind(504, HTML), 'down')
  assert.equal(kind(503, '{"status":"not ready"}'), 'starting')
  assert.equal(kind(500, HTML), 'broken')
})

test('a 200 with a page instead of JSON is not a good answer', () => {
  assert.equal(kind(200, HTML), 'unexpected')
  assert.equal(kind(200, '<gpx/>', false), null)
  assert.equal(kind(200, '[]'), null)
})

test('ORS: a 404 with its code is an answer of the service', () => {
  const text = '{"error":{"code":2010,"message":"Could not find routable point"},"info":{}}'
  assert.deepEqual(classify(404, text), { kind: 'refused', status: 404, code: 2010, detail: 'Could not find routable point' })
})

test('the error of each service, in its own shape', () => {
  assert.equal(errorDetail({ error: 'Unable to geocode' }).detail, 'Unable to geocode')
  assert.equal(errorDetail({ message: 'q parameter is required' }).detail, 'q parameter is required')
  assert.equal(errorDetail({ lang: [{ message: 'Language is not supported', args: {} }] }).detail, 'Language is not supported')
  assert.equal(errorDetail({ title: '404 Not Found' }).detail, '404 Not Found')
  for (const body of [null, 'text', [], {}, { error: null }, { error: { code: 'x' } }]) {
    assert.deepEqual(errorDetail(body), { code: null, detail: null })
  }
})
