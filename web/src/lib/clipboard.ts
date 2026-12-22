import { t } from './i18n.ts'
import { notify } from '../state.ts'

/** navigator.clipboard only exists with HTTPS or localhost. */
function copyOldWay(text: string): boolean {
  const area = document.createElement('textarea')
  area.value = text
  area.readOnly = true
  area.className = 'offscreen'
  // Inside the open dialog, if there is one: outside it nothing takes focus
  const host = document.querySelector('dialog[open]') ?? document.body
  const focused = document.activeElement
  host.append(area)
  area.select()
  const done = document.execCommand('copy')
  area.remove()
  if (focused instanceof HTMLElement) focused.focus()
  return done
}

export async function copy(text: string): Promise<void> {
  let done = false
  try {
    await navigator.clipboard.writeText(text)
    done = true
  } catch {
    done = copyOldWay(text)
  }
  notify(t(done ? 'copied' : 'copyFailed'), 2)
}
