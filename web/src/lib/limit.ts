/**
 * A signal for fetch() with a time limit, and that also follows another one.
 * AbortSignal.any() and AbortSignal.timeout() do this, but not in iOS 16.
 */
export function withLimit(seconds: number, signal?: AbortSignal) {
  const controller = new AbortController()
  const limit = { signal: controller.signal, expired: false, clear }
  const abort = () => controller.abort()
  const timer = setTimeout(() => {
    limit.expired = true
    abort()
  }, seconds * 1000)
  if (signal?.aborted) abort()
  signal?.addEventListener('abort', abort)

  function clear(): void {
    clearTimeout(timer)
    signal?.removeEventListener('abort', abort)
  }
  return limit
}
