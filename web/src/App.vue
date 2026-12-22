<script setup lang="ts">
import { onBeforeUnmount, onMounted, ref, useTemplateRef, watch, type Component } from 'vue'
import Icon, { type IconName } from './components/Icon.vue'
import MapView from './components/MapView.vue'
import MatrixPanel from './components/MatrixPanel.vue'
import PlaceCard from './components/PlaceCard.vue'
import ReachPanel from './components/ReachPanel.vue'
import RequestsPanel from './components/RequestsPanel.vue'
import RoutePanel from './components/RoutePanel.vue'
import SearchPanel from './components/SearchPanel.vue'
import ServicesDialog from './components/ServicesDialog.vue'
import { t } from './lib/i18n.ts'
import { wide } from './lib/layout.ts'
import { locate, locating } from './lib/location.ts'
import { SERVICE_NAMES, SERVICES } from './lib/types.ts'
import { config, openTab, place, recheckServices, services, sheet, tab, TABS, toast, type Tab } from './state.ts'

const panels: Record<Tab, Component> = {
  search: SearchPanel,
  route: RoutePanel,
  reach: ReachPanel,
  matrix: MatrixPanel,
  requests: RequestsPanel,
}
const icons: Record<Tab, IconName> = { search: 'search', route: 'route', reach: 'reach', matrix: 'matrix', requests: 'requests' }

const dialog = useTemplateRef('dialog')
const content = useTemplateRef('content')
// Each section starts at its beginning, not where the previous one was
watch([tab, place], () => content.value?.scrollTo(0, 0), { flush: 'post' })

// --- Panel of the phone: drag the handle, or press it to go to the next height

const panel = useTemplateRef('panel')
const dragged = ref<number | null>(null)
let grab: { y: number; height: number; moved: boolean } | null = null

function grabHandle(event: PointerEvent): void {
  if (event.button !== 0) return
  grab = { y: event.clientY, height: panel.value!.getBoundingClientRect().height, moved: false }
  ;(event.currentTarget as HTMLElement).setPointerCapture(event.pointerId)
}
function moveHandle(event: PointerEvent): void {
  if (!grab) return
  const move = grab.y - event.clientY
  if (Math.abs(move) > 6) grab.moved = true
  if (grab.moved) dragged.value = Math.min(innerHeight - 56, Math.max(84, grab.height + move))
}
function dropHandle(): void {
  if (dragged.value !== null) {
    const part = dragged.value / innerHeight
    sheet.value = part < 0.28 ? 'peek' : part < 0.68 ? 'half' : 'full'
  }
  dragged.value = null
  // The click comes after this one, and needs to know
  setTimeout(() => (grab = null))
}
function pressHandle(): void {
  if (grab?.moved) return
  sheet.value = sheet.value === 'half' ? 'full' : 'half'
}

// --- Tabs with the keyboard, as in the ARIA pattern

function arrow(event: KeyboardEvent): void {
  const step = { ArrowRight: 1, ArrowLeft: -1 }[event.key]
  if (!step) return
  event.preventDefault()
  const next = TABS[(TABS.indexOf(tab.value) + step + TABS.length) % TABS.length]!
  openTab(next)
  document.getElementById(`tab-${next}`)?.focus()
}

function pressTab(name: Tab): void {
  // Pressing the open one hides the panel, to see the map
  if (!wide.value && name === tab.value && !place.value && sheet.value !== 'peek') sheet.value = 'peek'
  else openTab(name)
}

const back = () => {
  if (document.visibilityState === 'visible') recheckServices(60_000)
}
const online = () => recheckServices(0)
onMounted(() => {
  document.addEventListener('visibilitychange', back)
  addEventListener('online', online)
})
onBeforeUnmount(() => {
  document.removeEventListener('visibilitychange', back)
  removeEventListener('online', online)
})
</script>

<template>
  <div class="app" :class="[`sheet-${sheet}`, wide ? 'wide' : 'narrow', { dragging: dragged !== null }]" :style="dragged === null ? {} : { '--sheet': `${dragged}px` }">
    <main class="stage">
      <MapView :locating="locating" @locate="locate" />
      <button type="button" class="pill" @click="dialog?.open()">
        <strong>MapOps</strong>
        <span v-for="service in SERVICES" :key="service"><i class="dot" :class="services[service].state" />{{ service === 'ors' ? 'ORS' : SERVICE_NAMES[service] }}<span class="offscreen">: {{ t(services[service].state) }}</span></span>
      </button>
      <p class="toast" role="status" :class="{ on: toast }">{{ toast }}</p>
      <p class="attribution">
        <template v-if="config.tiles">
          <a v-if="config.tiles.attributionUrl" :href="config.tiles.attributionUrl" target="_blank" rel="noopener noreferrer">{{ config.tiles.attribution }}</a>
          <template v-else>{{ config.tiles.attribution }}</template>
        </template>
        <!-- The results are OpenStreetMap data too, whatever is behind them -->
        <template v-if="!config.tiles || !config.tiles.attribution.includes('OpenStreetMap')">
          {{ t('mapData') }} <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener noreferrer">© OpenStreetMap contributors</a>
        </template>
      </p>
    </main>

    <!-- The height that the panel is going to have, without its transition -->
    <i class="sheet-size" />
    <aside ref="panel" class="panel">
      <button
        type="button" class="handle" :aria-label="t('resize')" :aria-expanded="sheet !== 'peek'"
        @pointerdown="grabHandle" @pointermove="moveHandle" @pointerup="dropHandle" @pointercancel="dropHandle" @click="pressHandle"
      />
      <div class="tabs" role="tablist" :aria-label="t('sections')" @keydown="arrow">
        <button
          v-for="name in TABS" :id="`tab-${name}`" :key="name" type="button" role="tab" aria-controls="section"
          :aria-selected="tab === name" :tabindex="tab === name ? 0 : -1" @click="pressTab(name)"
        ><Icon :name="icons[name]" />{{ t(name) }}</button>
      </div>
      <div id="section" ref="content" class="content" role="tabpanel" :aria-labelledby="`tab-${tab}`" :inert="!wide && sheet === 'peek'">
        <PlaceCard v-if="place" :place="place" />
        <div v-show="!place">
          <KeepAlive><component :is="panels[tab]" /></KeepAlive>
        </div>
      </div>
    </aside>
    <ServicesDialog ref="dialog" />
  </div>
</template>
