/** One argument for a POSIX shell. Inside single quotes only ' is special. */
export function shellQuote(text: string): string {
  return `'${text.replaceAll('\0', '').replaceAll("'", `'\\''`)}'`
}

export interface CurlRequest {
  method: string
  /** Absolute */
  url: string
  headers: Record<string, string>
  body: string | null
}

export function toCurl({ method, url, headers, body }: CurlRequest): string {
  // --globoff: otherwise curl gives a meaning to [ ] { } in the URL.
  // --data-raw: unlike -d, it does not read a file when the body starts with @
  const parts = [`curl --globoff ${shellQuote(url)}`]
  if (method !== (body === null ? 'GET' : 'POST')) parts.push(`-X ${shellQuote(method)}`)
  for (const [name, value] of Object.entries(headers)) parts.push(`-H ${shellQuote(`${name}: ${value}`)}`)
  if (body !== null) parts.push(`--data-raw ${shellQuote(body)}`)
  return parts.join(' \\\n  ')
}
