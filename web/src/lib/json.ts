/**
 * Indented JSON with the lists of numbers on one line: a route has hundreds of
 * coordinates, unreadable with one number per line. Text that is not JSON comes
 * back as it is.
 */
export function formatJson(text: string): string {
  try {
    return print(JSON.parse(text), '')
  } catch {
    // Not JSON, or nested too deep to go through it
    return text
  }
}

const isNumber = (value: unknown) => typeof value === 'number' || value === null

function print(value: unknown, indent: string): string {
  if (typeof value !== 'object' || value === null) return JSON.stringify(value)
  const inner = `${indent}  `
  if (Array.isArray(value)) {
    if (value.every(isNumber)) return `[${value.map((item) => JSON.stringify(item)).join(', ')}]`
    return `[\n${value.map((item) => inner + print(item, inner)).join(',\n')}\n${indent}]`
  }
  const lines = Object.entries(value).map(([key, item]) => `${inner}${JSON.stringify(key)}: ${print(item, inner)}`)
  return lines.length ? `{\n${lines.join(',\n')}\n${indent}}` : '{}'
}
