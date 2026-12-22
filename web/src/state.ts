import { computed, reactive, ref, shallowReactive, shallowRef, watch } from 'vue'
import { DEFAULTS, parseConfig, UNREADABLE, type Config } from './lib/config.ts'
import { ApiError, type Failure } from './lib/failure.ts'
import { formatPoint } from './lib/geo.ts'
import type { Hit, Near } from './lib/geocoders.ts'
import { fetchJson } from './lib/http.ts'
import { t } from './lib/i18n.ts'
import { withLimit } from './lib/limit.ts'
import { parseStatus, type Isochrone, type OrsStatus, type Route } from './lib/ors.ts'
import { load, save } from './lib/storage.ts'
import { SERVICES, type Bounds, type Geocoder, type Point, type Service } from './lib/types.ts'

// --- Configuration

export const config = shallowRef<Config>(DEFAULTS)
export const configProblems = shallowRef<string[]>([])

export async function loadConfig(): Promise<void> {
  // Nothing is on the screen until this ends
  const limit = withLimit(3)
  try {
    const response = await fetch('./config.json', { cache: 'no-cache', signal: limit.signal })
    // Without the file, the defaults are right
    if (response.status === 404) return
    if (!response.ok) throw new Error(String(response.status))
    const parsed = parseConfig(await response.json(), location.origin)
    config.value = parsed.config
    configProblems.value = parsed.problems
  } catch {
    config.value = UNREADABLE
    configProblems.value = ['config.json']
  } finally {
    limit.clear()
  }
}

// --- What this browser remembers (lib/storage.ts says what)

export const saved = reactive(load())
watch(saved, () => save(saved))

// --- Services

export interface ServiceState {
  state: 'checking' | 'up' | 'starting' | 'down'
  failure: Failure | null
  version: string
  /** Date of the map data, as the service gives it */
  date: string
}

const initial = (): ServiceState => ({ state: 'checking', failure: null, version: '', date: '' })
export const services = shallowReactive<Record<Service, ServiceState>>({
  nominatim: initial(),
  photon: initial(),
  ors: initial(),
})
export const orsStatus = shallowRef<OrsStatus | null>(null)

const get = async (service: Service, path: string) =>
  (await fetchJson(service, config.value.api[service] + path, { log: false, timeout: 20 })).data as Record<string, unknown> | null

const probes: Record<Service, () => Promise<Omit<ServiceState, 'failure'>>> = {
  async nominatim() {
    const data = await get('nominatim', '/status?format=json')
    // It says 200 even when its database is gone: the truth is in "status"
    const state = data?.status === 0 ? 'up' : 'down'
    return { state, version: String(data?.software_version ?? ''), date: String(data?.data_updated ?? '') }
  },
  async photon() {
    const data = await get('photon', '/status')
    return { state: 'up', version: String(data?.version ?? ''), date: String(data?.import_date ?? '') }
  },
  async ors() {
    const health = await get('ors', '/v2/health')
    if (health?.status !== 'ready') return { state: 'starting', version: '', date: '' }
    const status = parseStatus(await get('ors', '/v2/status'))
    orsStatus.value = status
    return { state: 'up', version: status.version, date: status.osmDate }
  },
}

let checkedAt = 0

export async function checkServices(): Promise<void> {
  checkedAt = Date.now()
  await Promise.all(
    SERVICES.map(async (service) => {
      services[service] = { ...services[service], state: 'checking' }
      try {
        services[service] = { ...(await probes[service]()), failure: null }
      } catch (error) {
        const failure = error instanceof ApiError ? error.failure : null
        services[service] = { ...initial(), state: failure?.kind === 'starting' ? 'starting' : 'down', failure }
      }
    }),
  )
}

/** Checks again when something suggests that the state has changed, not on a timer. */
export function recheckServices(olderThan = 5_000): void {
  if (Date.now() - checkedAt > olderThan) void checkServices()
}

/** The chosen geocoder, or the other one when only that works. */
export function availableEngine(engine: Geocoder): Geocoder {
  const other = engine === 'photon' ? 'nominatim' : 'photon'
  return services[engine].state === 'down' && services[other].state === 'up' ? other : engine
}

// --- Panel

export const TABS = ['search', 'route', 'reach', 'matrix', 'requests'] as const
export type Tab = (typeof TABS)[number]
export const tab = ref<Tab>('search')
/** Height of the panel on a phone */
export const sheet = ref<'peek' | 'half' | 'full'>('half')

export function openTab(name: Tab): void {
  tab.value = name
  place.value = null
  // Whatever it was, with the map in sight
  sheet.value = 'half'
}

// --- Map: what MapView.vue draws and what it reports

export const near = shallowRef<Near | null>(null)
export const hits = shallowRef<{ engine: Geocoder; list: Hit[] }[]>([])
export const activeHit = shallowRef<Hit | null>(null)
export const route = shallowRef<Route | null>(null)
export const isochrones = shallowRef<Isochrone[]>([])
export const position = shallowRef<(Point & { accuracy: number }) | null>(null)
/** Something to bring into view. Always a new object, so that it can repeat */
export const focus = shallowRef<{ bounds: Bounds } | { point: Point; zoom?: number } | null>(null)

// --- A point of the map, with what there is

export interface Place {
  point: Point
  /** When it comes from a search, there is nothing to look up */
  hit: Hit | null
}
export const place = shallowRef<Place | null>(null)

export function openPlace(point: Point, hit: Hit | null = null): void {
  if (picking.value !== null) {
    setStop(picking.value, point, hit?.name)
    return
  }
  place.value = { point, hit }
  if (sheet.value !== 'half') sheet.value = 'half'
}

// --- Stops, shared by routes, reach and matrix

export interface Stop {
  id: number
  point: Point | null
  label: string
}

let nextStop = 1
const emptyStop = (): Stop => ({ id: nextStop++, point: null, label: '' })
export const stops = ref<Stop[]>([emptyStop(), emptyStop()])
export const filled = computed(() => stops.value.filter((stop): stop is Stop & { point: Point } => stop.point !== null))
/** The stop that the next place chosen will fill */
export const picking = ref<number | null>(null)
let pickedFrom: Tab = 'route'

/** A to Z, and then numbers */
export const letter = (index: number): string => (index < 26 ? String.fromCharCode(65 + index) : String(index + 1))

export function stopName(index: number): string {
  if (index === 0) return t('start')
  return index === stops.value.length - 1 ? t('end') : t('stop', { letter: letter(index) })
}

export function startPicking(id: number): void {
  pickedFrom = tab.value
  openTab('search')
  picking.value = id
}

export function stopPicking(): void {
  if (picking.value === null) return
  picking.value = null
  openTab(pickedFrom)
}

export function setStop(id: number, point: Point, label = ''): void {
  stops.value = stops.value.map((stop) => (stop.id === id ? { id, point, label: label || formatPoint(point) } : stop))
  stopPicking()
}

export function placeAs(role: 'from' | 'to' | 'stop', point: Point, label = ''): void {
  const list = stops.value
  const last = list.at(-1)!
  // From the search, the next thing is the route; elsewhere, stay
  if (tab.value === 'search' || tab.value === 'requests') tab.value = 'route'
  place.value = null
  if (role === 'from') setStop(list[0]!.id, point, label)
  else if (role === 'to') setStop(last.id, point, label)
  else {
    const free = list.find((stop) => stop.point === null)
    const stop = free ?? emptyStop()
    // A new stop goes before the end, which stays the end
    if (!free) stops.value = [...list.slice(0, -1), stop, last]
    setStop(stop.id, point, label)
  }
}

export function moveStop(index: number, step: -1 | 1): void {
  const list = [...stops.value]
  const [stop] = list.splice(index, 1)
  if (stop) list.splice(index + step, 0, stop)
  stops.value = list
}

export function removeStop(id: number): void {
  const list = stops.value.filter((stop) => stop.id !== id)
  while (list.length < 2) list.push(emptyStop())
  stops.value = list
}

export function addEmptyStop(): void {
  const stop = emptyStop()
  stops.value = [...stops.value, stop]
  startPicking(stop.id)
}

export const clearStops = (): void => void (stops.value = [emptyStop(), emptyStop()])
export const reverseStops = (): void => void (stops.value = [...stops.value].reverse())

// --- Short messages over the map

export const toast = ref('')
let toastTimer: ReturnType<typeof setTimeout> | undefined
export function notify(message: string, seconds = 6): void {
  toast.value = message
  clearTimeout(toastTimer)
  toastTimer = setTimeout(() => (toast.value = ''), seconds * 1000)
}
