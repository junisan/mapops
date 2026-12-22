export type FailureKind =
  | 'offline' // the browser says there is no network
  | 'network' // no answer at all
  | 'timeout'
  | 'forbidden' // 401, 403
  | 'missing' // 404 of the web server: it does not publish that address
  | 'busy' // 429
  | 'down' // 502, 504: the web server is there, the service is not
  | 'starting' // 503
  | 'refused' // the service understood the request and says no
  | 'broken' // any other error
  | 'unexpected' // an answer, but not one of this service

export interface Failure {
  kind: FailureKind
  status: number | null
  /** Error code of ORS */
  code: number | null
  /** Words of the service. Untrusted text */
  detail: string | null
}

const isObject = (value: unknown): value is Record<string, unknown> => typeof value === 'object' && value !== null

/**
 * Each service has its own shape: {error:{code,message}}, {error}, {message},
 * {title}, and Photon also {parameter:[{message}]}
 */
export function errorDetail(body: unknown): { code: number | null; detail: string | null } {
  if (!isObject(body)) return { code: null, detail: null }
  const inner = isObject(body.error) ? body.error : body
  const listed = Object.values(body).flatMap((value) => (Array.isArray(value) ? value : []))[0]
  const nested = isObject(listed) ? listed.message : undefined
  const text = [inner.message, body.error, body.message, body.detail, body.title, nested].find(
    (value) => typeof value === 'string' && value !== '',
  )
  return {
    code: isObject(body.error) && typeof body.error.code === 'number' ? body.error.code : null,
    detail: typeof text === 'string' ? text.slice(0, 500) : null,
  }
}

export function parseJson(text: string): unknown {
  try {
    return JSON.parse(text)
  } catch {
    return undefined
  }
}

/** null when the answer is good. */
export function classify(status: number, text: string, wantsJson = true): Failure | null {
  const body = parseJson(text)
  const fail = (kind: FailureKind): Failure => ({ kind, status, ...errorDetail(body) })
  if (status >= 200 && status < 300) return wantsJson && body === undefined ? fail('unexpected') : null
  if (status === 401 || status === 403) return fail('forbidden')
  if (status === 429) return fail('busy')
  if (status === 502 || status === 504) return fail('down')
  if (status === 503) return fail('starting')
  // ORS answers 404 too, for "no route": it brings its JSON, nginx brings HTML
  if (status === 404 && !isObject(body)) return fail('missing')
  if (status >= 400 && status < 500 && errorDetail(body).detail) return fail('refused')
  return fail('broken')
}

export class ApiError extends Error {
  readonly failure: Failure
  constructor(failure: Failure) {
    super(failure.kind)
    this.failure = failure
  }
}
