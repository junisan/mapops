<script setup lang="ts">
import * as L from 'leaflet'
import { onBeforeUnmount, onMounted, ref, useTemplateRef, watch } from 'vue'
import { formatPoint } from '../lib/geo.ts'
import { t } from '../lib/i18n.ts'
import { wide } from '../lib/layout.ts'
import type { Bounds, Point } from '../lib/types.ts'
import {
  activeHit, config, focus, hits, isochrones, letter, near, notify, openPlace, place, position, route, saved,
  setStop, sheet, stopName, stops, tab,
} from '../state.ts'
import Icon from './Icon.vue'

const element = useTemplateRef('element')
const zoomedIn = ref(false)
const zoomedOut = ref(false)
let map: L.Map | undefined

const at = ({ lat, lon }: Point): L.LatLngTuple => [lat, lon]
const box = ([south, west, north, east]: Bounds): L.LatLngBoundsLiteral => [[south, west], [north, east]]

/**
 * Markers are elements of ours with plain text inside. Leaflet takes strings
 * as HTML, and these come from OpenStreetMap: never give it one.
 */
function pin(className: string, text: string, size: number, tip = false): L.DivIcon {
  const span = document.createElement('span')
  span.textContent = text
  return L.divIcon({ html: span, className: `pin ${className}`, iconSize: [size, size], iconAnchor: [size / 2, tip ? size + 5 : size / 2] })
}

/** What is over the map, so that nothing ends up behind it: a pin is 35 px tall. */
function padding(): L.FitBoundsOptions {
  const height = map!.getSize().y
  const panel = wide.value ? 0 : (document.querySelector('.sheet-size')?.clientHeight ?? 0)
  const bottom = Math.min(panel, height * 0.62) + 28
  // The rest must be larger than nothing, or Leaflet finds no zoom
  const top = Math.max(0, Math.min(96, height - bottom - 60))
  return { paddingTopLeft: [28, top], paddingBottomRight: [72, bottom] }
}

function show(target: NonNullable<typeof focus.value>): void {
  if (!map) return
  const animate = !matchMedia('(prefers-reduced-motion: reduce)').matches
  if ('bounds' in target) map.fitBounds(box(target.bounds), { ...padding(), maxZoom: 17, animate })
  else {
    const zoom = target.zoom ?? Math.max(map.getZoom(), 16)
    map.fitBounds([at(target.point), at(target.point)], { ...padding(), maxZoom: Math.min(zoom, map.getMaxZoom()), animate })
  }
}

onMounted(() => {
  const { tiles, view } = config.value
  const start = saved.view ?? view
  map = L.map(element.value!, {
    zoomControl: false,
    // Its text goes in as HTML; App.vue shows the attribution instead
    attributionControl: false,
    center: start ? at(start) : [25, 5],
    zoom: start?.zoom ?? 2,
    minZoom: 2,
    maxZoom: tiles?.maxZoom ?? 19,
    worldCopyJump: true,
  })
  L.control.scale({ imperial: false, position: 'bottomleft' }).addTo(map)

  if (tiles) {
    let loaded = 0
    let failed = 0
    L.tileLayer(tiles.url, {
      maxZoom: tiles.maxZoom,
      // OpenStreetMap wants to know the site. Only its origin, and whatever
      // policy the web server sets for the page
      referrerPolicy: 'strict-origin',
    })
      .on('tileload', () => loaded++)
      .on('tileerror', () => {
        if (++failed === 4 && loaded === 0) notify(t('tilesFailed'))
      })
      .addTo(map)
  }

  const report = () => {
    const [center, bounds, zoom] = [map!.getCenter().wrap(), map!.getBounds(), map!.getZoom()]
    near.value = {
      lat: center.lat, lon: center.lng, zoom,
      bounds: [Math.max(-90, bounds.getSouth()), Math.max(-180, bounds.getWest()), Math.min(90, bounds.getNorth()), Math.min(180, bounds.getEast())],
    }
    zoomedIn.value = zoom >= map!.getMaxZoom()
    zoomedOut.value = zoom <= map!.getMinZoom()
  }
  report()
  map.on('moveend', () => {
    report()
    const { lat, lon, zoom } = near.value!
    saved.view = { lat: Number(lat.toFixed(5)), lon: Number(lon.toFixed(5)), zoom }
  })

  // A double tap is a zoom: wait to know that it is not one
  let timer: ReturnType<typeof setTimeout> | undefined
  map.on('click', (event) => {
    clearTimeout(timer)
    const { lat, lng } = event.latlng.wrap()
    timer = setTimeout(() => openPlace({ lat, lon: lng }), 260)
  })
  map.on('dblclick zoomstart movestart', () => clearTimeout(timer))

  const layer = () => L.layerGroup().addTo(map!)
  const [areas, lines, hitPins, stopPins, others] = [layer(), layer(), layer(), layer(), layer()]
  const line = (points: Point[], className: string) =>
    L.polyline(points.map(at), { className, interactive: false, lineCap: 'round', lineJoin: 'round' })

  // Each section shows only its own
  watch([isochrones, tab], () => {
    areas.clearLayers()
    if (tab.value !== 'reach') return
    isochrones.value.forEach(({ polygons }, index) => {
      const className = `area area-${index % 5}`
      L.polygon(polygons.map((rings) => rings.map((ring) => ring.map(at))), { className, interactive: false }).addTo(areas)
    })
  }, { immediate: true })

  watch([route, tab], () => {
    lines.clearLayers()
    const found = route.value
    if (!found || tab.value !== 'route') return
    line(found.line, 'route-casing').addTo(lines)
    line(found.line, 'route-line').addTo(lines)
  }, { immediate: true })

  watch([hits, activeHit, tab], () => {
    hitPins.clearLayers()
    if (tab.value !== 'search') return
    for (const { engine, list } of hits.value) {
      list.forEach((hit, index) => {
        const active = hit === activeHit.value
        L.marker(at(hit), {
          icon: pin(`hit ${engine}${active ? ' active' : ''}`, String(index + 1), 26),
          title: hit.name,
          zIndexOffset: active ? 500 : -index,
        })
          .on('click', () => {
            activeHit.value = hit
            openPlace(hit, hit)
          })
          .addTo(hitPins)
      })
    }
  }, { immediate: true })

  watch(stops, (list) => {
    stopPins.clearLayers()
    list.forEach((stop, index) => {
      if (!stop.point) return
      L.marker(at(stop.point), {
        icon: pin('stop', letter(index), 30, true),
        title: `${stopName(index)}: ${stop.label}`,
        draggable: true,
        zIndexOffset: 1000,
      })
        .on('dragend', (event) => {
          const { lat, lng } = (event.target as L.Marker).getLatLng().wrap()
          setStop(stop.id, { lat, lon: lng })
        })
        .addTo(stopPins)
    })
  }, { immediate: true })

  watch([place, position], () => {
    others.clearLayers()
    if (position.value) {
      L.circle(at(position.value), { radius: position.value.accuracy, className: 'accuracy', interactive: false }).addTo(others)
      L.marker(at(position.value), { icon: pin('here', '', 18), interactive: false, keyboard: false }).addTo(others)
    }
    if (place.value) {
      L.marker(at(place.value.point), {
        icon: pin('spot', '', 22, true), interactive: false, keyboard: false, zIndexOffset: 2000,
        title: formatPoint(place.value.point),
      }).addTo(others)
    }
  }, { immediate: true })

  // Once the panel has its new height
  watch(focus, (target) => target && requestAnimationFrame(() => show(target)), { flush: 'post' })
})

onBeforeUnmount(() => map?.remove())

const emit = defineEmits<{ locate: [] }>()
defineProps<{ locating: boolean }>()
</script>

<template>
  <div ref="element" class="map" role="region" :aria-label="t('map')" />
  <div v-show="wide || sheet !== 'full'" class="controls">
    <button type="button" :aria-label="t('zoomIn')" :title="t('zoomIn')" :disabled="zoomedIn" @click="map?.zoomIn()"><Icon name="plus" /></button>
    <button type="button" :aria-label="t('zoomOut')" :title="t('zoomOut')" :disabled="zoomedOut" @click="map?.zoomOut()"><Icon name="minus" /></button>
    <button type="button" :aria-label="t('myLocation')" :title="t('myLocation')" :aria-busy="locating" @click="emit('locate')"><Icon name="locate" /></button>
  </div>
</template>
