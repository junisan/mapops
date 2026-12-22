import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { test } from 'node:test'
import { shellQuote, toCurl } from './curl.ts'

const NASTY = `it's $(touch /tmp/x) \`id\` "q" \\ \\' !! ; & | > * ~ \n second line @file ñ 日本 {a,b} [1-3] %20`

/** What a real shell passes to curl. */
function argumentsOf(command: string): string[] {
  const script = `curl() { printf '%s\\0' "$@"; }\n${command}`
  return execFileSync('sh', ['-c', script], { encoding: 'utf8' }).split('\0').slice(0, -1)
}

test('a shell gives back exactly the same text', () => {
  assert.deepEqual(argumentsOf(`curl ${shellQuote(NASTY)}`), [NASTY])
  assert.deepEqual(argumentsOf(`curl ${shellQuote('')}`), [''])
})

test('GET', () => {
  const url = `https://mapops.example.com/photon/api?q=${NASTY}`
  assert.deepEqual(argumentsOf(toCurl({ method: 'GET', url, headers: { 'Accept-Language': 'es' }, body: null })), [
    '--globoff', url, '-H', 'Accept-Language: es',
  ])
})

test('POST, also with a body that starts with @ and with an empty one', () => {
  for (const body of [`@/etc/passwd ${NASTY}`, '']) {
    assert.deepEqual(argumentsOf(toCurl({ method: 'POST', url: 'https://mapops.example.com/x', headers: {}, body })), [
      '--globoff', 'https://mapops.example.com/x', '--data-raw', body,
    ])
  }
})
