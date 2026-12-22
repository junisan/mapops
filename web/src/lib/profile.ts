import { computed } from 'vue'
import { orsStatus, saved } from '../state.ts'
import { formatDistance, t } from './i18n.ts'

/** The profile in use: the last one chosen if this server has it, or its first. */
export const profile = computed(() => {
  const list = orsStatus.value?.profiles ?? []
  return list.find(({ name }) => name === saved.profile) ?? list[0] ?? null
})

/** Limits of routes. ORS does not publish those of the other services. */
export const routeLimits = computed(() => {
  const { maxDistance, maxPoints } = profile.value ?? {}
  const limits = [
    maxDistance ? t('limitDistance', { distance: formatDistance(maxDistance) }) : '',
    maxPoints ? t('limitPoints', { count: maxPoints }) : '',
  ].filter(Boolean)
  return limits.length ? t('limits', { limits: limits.join(t('and')) }) : ''
})
