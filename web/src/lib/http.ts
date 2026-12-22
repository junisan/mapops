import { shallowReactive } from 'vue'
import { ApiError, classify, parseJson, type Failure } from './failure.ts'
import { withLimit } from './limit.ts'
import type { Service } from './types.ts'

/** One request and its answer, as the Requests tab shows them. */
export interface Exchange {
  id: number
  service: Service
  method: string
  /** Prefix, path and query, without the origin */
  url: string
  headers: Record<string, string>
  body: string | null
  status: number | null
  ms: number
  text: string
  failure: Failure | null
}

export interface RequestOptions {
  method?: string
  body?: string | null
  signal?: AbortSignal
  /** Seconds. nginx gives up at 60, and its answer says more than ours */
  timeout?: number
  /** false: any kind of answer is good, not only JSON */
  json?: boolean
  /** false: do not keep it in the list (the checks of the services) */
  log?: boolean
}

const KEEP = 30
let nextId = 1

/** Newest first. In memory only: it is gone when the page closes. */
export const exchanges = shallowReactive<Exchange[]>([])

/** The languages of the browser, in order. Explicit so that curl can repeat it. */
export function acceptLanguage(languages: readonly string[]): string {
  return languages
    .filter((language) => /^[A-Za-z0-9-]+$/.test(language))
    .slice(0, 5)
    .map((language, index) => (index ? `${language};q=${(1 - index * 0.1).toFixed(1)}` : language))
    .join(',')
}

export function headersFor(service: Service, body: string | null): Record<string, string> {
  const headers: Record<string, string> = {}
  const languages = acceptLanguage(navigator.languages)
  // ORS takes the language in the body
  if (service !== 'ors' && languages) headers['Accept-Language'] = languages
  if (body !== null) headers['Content-Type'] = 'application/json'
  return headers
}

export function query(params: Record<string, string | number | undefined>): string {
  const search = new URLSearchParams()
  for (const [name, value] of Object.entries(params)) if (value !== undefined) search.set(name, String(value))
  return `?${search}`
}

/**
 * Resolves with the answer, good or bad: look at `failure`. It only rejects,
 * with an AbortError, when the caller cancels through its signal.
 */
export async function exchange(service: Service, url: string, options: RequestOptions = {}): Promise<Exchange> {
  const { body = null, signal, timeout = 65, json = true, log = true } = options
  const method = options.method ?? (body === null ? 'GET' : 'POST')
  const headers = headersFor(service, body)
  const limit = withLimit(timeout, signal)
  const started = performance.now()
  let status: number | null = null
  let text = ''
  let failure: Failure | null
  try {
    const response = await fetch(url, {
      method,
      headers,
      body,
      signal: limit.signal,
      cache: 'no-store',
    })
    status = response.status
    text = await response.text()
    failure = classify(status, text, json)
  } catch (error) {
    if (signal?.aborted) throw error
    const kind = limit.expired ? 'timeout' : navigator.onLine ? 'network' : 'offline'
    failure = { kind, status, code: null, detail: null }
  } finally {
    limit.clear()
  }
  const ms = Math.round(performance.now() - started)
  const result = { id: nextId++, service, method, url, headers, body, status, ms, text, failure }
  if (log) {
    exchanges.unshift(result)
    exchanges.length = Math.min(exchanges.length, KEEP)
  }
  return result
}

/** The parsed answer of a request that must go well. */
export async function fetchJson(
  service: Service,
  url: string,
  options?: RequestOptions,
): Promise<{ data: unknown; ms: number }> {
  const { failure, text, ms } = await exchange(service, url, options)
  if (failure) throw new ApiError(failure)
  return { data: parseJson(text), ms }
}
