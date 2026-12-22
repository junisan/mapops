import { onScopeDispose, ref, shallowRef } from 'vue'
import { recheckServices } from '../state.ts'
import { ApiError, type Failure } from './failure.ts'

/**
 * A request that a newer one replaces: starting it again cancels the previous
 * one, whose answer can no longer arrive late and overwrite the good one.
 */
export function useTask() {
  const running = ref(false)
  const slow = ref(false)
  const failure = shallowRef<Failure | null>(null)
  let controller: AbortController | null = null
  let timer: ReturnType<typeof setTimeout> | undefined

  function cancel(): void {
    controller?.abort()
    controller = null
    clearTimeout(timer)
    running.value = slow.value = false
  }

  async function run(work: (signal: AbortSignal) => Promise<void>): Promise<void> {
    cancel()
    const mine = (controller = new AbortController())
    running.value = true
    failure.value = null
    timer = setTimeout(() => (slow.value = true), 5_000)
    try {
      await work(mine.signal)
    } catch (error) {
      if (mine.signal.aborted) return
      if (!(error instanceof ApiError)) throw error
      failure.value = error.failure
      if (['down', 'starting', 'network'].includes(error.failure.kind)) recheckServices()
    } finally {
      if (controller === mine) cancel()
    }
  }

  onScopeDispose(cancel)
  return { running, slow, failure, run, cancel }
}
