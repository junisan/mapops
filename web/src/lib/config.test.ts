import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { DEFAULTS, parseConfig, parsePrefix, parseTileUrl, UNREADABLE } from './config.ts'

const ORIGIN = 'https://mapops.example.com'
const parse = (value: unknown) => parseConfig(value, ORIGIN)

test('the file that is published holds the defaults', () => {
  const file = JSON.parse(readFileSync(new URL('../../public/config.json', import.meta.url), 'utf8'))
  assert.deepEqual(parse(file), { config: DEFAULTS, problems: [] })
  assert.deepEqual(parse({}), { config: DEFAULTS, problems: [] })
})

test('prefixes stay on this site', () => {
  assert.equal(parsePrefix('/geo/ors/'), '/geo/ors')
  assert.equal(parsePrefix(''), '')
  for (const bad of ['//evil.example', 'https://evil.example', '/a/../b', '/a//b', '\\\\evil', 'ors', '/a?b', '/a b', 5, null]) {
    assert.equal(parsePrefix(bad), null, String(bad))
  }
})

test('tiles: https, or this same site', () => {
  for (const good of ['https://tiles.example.com/{z}/{x}/{y}{r}.png', 'https://{s}.tiles.example.com/{z}/{x}/{y}.png', '/tiles/{z}/{x}/{y}.png']) assert.equal(parseTileUrl(good, ORIGIN), good)
  for (const bad of ['http://tiles.example.com/{z}/{x}/{y}', 'javascript:{z}{x}{y}', 'data:,{z}{x}{y}', 'https://tiles.example.com/', 7, 'https://tiles.example.com/{z}/{x}/{y}.png?key={apikey}', 'https://{S}.example.com/{z}/{x}/{y}', '/{z}/{x}/{y}/{', '/{z}/{x}/{y}/{ z }']) {
    assert.equal(parseTileUrl(bad, ORIGIN), null, String(bad))
  }
})

test('a wrong tile server gives no tiles, not the default ones', () => {
  const { config, problems } = parse({ tiles: { url: 'http://tiles.example.com/{z}/{x}/{y}' } })
  assert.equal(config.tiles, null)
  assert.deepEqual(problems, ['tiles.url'])
  assert.equal(parse({ tiles: null }).config.tiles, null)
})

test('what is wrong is named and the rest is used', () => {
  const { config, problems } = parse({
    api: { ors: 'https://evil.example', photon: '/p' },
    tiles: { attribution: '© Example', attributionUrl: 'javascript:alert(1)', maxZoom: 99 },
    view: { lat: 1.5, lon: 420, zoom: 3 },
  })
  assert.deepEqual(problems, ['api.ors', 'tiles.maxZoom', 'tiles.attributionUrl', 'view'])
  assert.deepEqual(config.api, { ...DEFAULTS.api, photon: '/p' })
  assert.deepEqual(config.tiles, { url: DEFAULTS.tiles!.url, attribution: '© Example', attributionUrl: null, maxZoom: 19 })
  for (const bad of [null, [], 'x', 3]) assert.deepEqual(parse(bad), { config: UNREADABLE, problems: ['config.json'] })
})
