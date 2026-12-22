import { ref } from 'vue'
import { focus, notify, position } from '../state.ts'
import { t } from './i18n.ts'
import type { Point } from './types.ts'

export const locating = ref(false)

/** Asks the device. When it cannot be, it says why and gives null. */
export async function locate(): Promise<Point | null> {
  if (!isSecureContext || !navigator.geolocation) {
    notify(t('locationInsecure'), 8)
    return null
  }
  if (locating.value) return null
  locating.value = true
  try {
    const { coords } = await new Promise<GeolocationPosition>((resolve, reject) =>
      navigator.geolocation.getCurrentPosition(resolve, reject, { enableHighAccuracy: true, timeout: 15_000, maximumAge: 30_000 }),
    )
    const point = { lat: coords.latitude, lon: coords.longitude }
    position.value = { ...point, accuracy: coords.accuracy }
    focus.value = { point }
    return point
  } catch (error) {
    const denied = (error as GeolocationPositionError).code === 1
    notify(t(denied ? 'locationDenied' : 'locationFailed'), 8)
    return null
  } finally {
    locating.value = false
  }
}
