import { SERVICES, type Service } from './types.ts'

/**
 * new URL() has already resolved the plain "..". This finds the ones it leaves
 * for the server, such as ..%2f and ..%252f, or "..;" for a Java one.
 */
function stepsOut(path: string): boolean {
  let decoded = path
  try {
    for (let previous = ''; previous !== decoded; ) {
      previous = decoded
      decoded = decodeURIComponent(decoded)
    }
  } catch {
    return true
  }
  return /(^|[\\/])\.\.([\\/;]|$)/.test(decoded)
}

/**
 * The address of a request written by hand: which service it is for, and the
 * path and query to ask. null when it leaves this site or the three services.
 */
export function parseAddress(
  text: string,
  origin: string,
  prefixes: Record<Service, string>,
): { service: Service; url: string } | null {
  let url: URL
  try {
    url = new URL(text.trim(), origin)
  } catch {
    return null
  }
  // A path that starts with // would be another site for fetch()
  if (url.origin !== origin || url.username || url.password || url.pathname.startsWith('//')) return null
  if (stepsOut(url.pathname)) return null
  // The longest first: one prefix may start like another
  const service = [...SERVICES]
    .sort((a, b) => prefixes[b].length - prefixes[a].length)
    .find((name) => url.pathname.startsWith(`${prefixes[name]}/`))
  return service ? { service, url: url.pathname + url.search } : null
}
