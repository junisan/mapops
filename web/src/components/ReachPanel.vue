<script setup lang="ts">
import { computed, ref, useTemplateRef, watch } from 'vue'
import { boundsOf } from '../lib/geo.ts'
import { fetchJson } from '../lib/http.ts'
import { formatDistance, formatMinutes, t } from '../lib/i18n.ts'
import { isochronesBody, parseIsochrones, type RangeType } from '../lib/ors.ts'
import { profile } from '../lib/profile.ts'
import { reveal } from '../lib/reveal.ts'
import { useTask } from '../lib/task.ts'
import { config, filled, focus, isochrones, orsStatus, startPicking, stopName, stops } from '../state.ts'
import OrsFailure from './OrsFailure.vue'
import OrsGate from './OrsGate.vue'

const type = ref<RangeType>('time')
const amount = ref<Record<RangeType, number>>({ time: 10, distance: 5 })
const rings = ref(1)
const result = useTemplateRef('result')
const chosen = ref<number | null>(null)
const { running, slow, failure, run, cancel } = useTask()

const from = computed(() => filled.value.find(({ id }) => id === chosen.value) ?? filled.value[0] ?? null)
const nameOf = (id: number) => stopName(stops.value.findIndex((stop) => stop.id === id))
const valid = computed(() => Number.isFinite(amount.value[type.value]) && amount.value[type.value] > 0)

function calculate(): void {
  const name = profile.value?.name
  if (!from.value || !name || !valid.value) return
  const { point } = from.value
  isochrones.value = []
  void run(async (signal) => {
    const range = Math.round(amount.value[type.value] * (type.value === 'time' ? 60 : 1000))
    const body = isochronesBody(point, type.value, range, rings.value)
    const { data } = await fetchJson('ors', `${config.value.api.ors}/v2/isochrones/${name}`, { body, signal })
    shown.value = type.value
    isochrones.value = parseIsochrones(data)
    const bounds = boundsOf(isochrones.value.flatMap(({ polygons }) => polygons.flat(2)))
    if (bounds) focus.value = { bounds }
    void reveal(result)
  })
}

const shown = ref<RangeType>('time')
const format = (value: number) => (shown.value === 'time' ? formatMinutes(value) : formatDistance(value))

// What is on the map must be what the form says
watch([type, amount, rings, () => from.value?.point, () => profile.value?.name], () => {
  cancel()
  failure.value = null
  isochrones.value = []
}, { deep: true })
</script>

<template>
  <form @submit.prevent="calculate">
    <p class="hint">{{ t('reachHint') }}</p>
    <label v-if="filled.length > 1" class="labelled">
      <span>{{ t('from') }}</span>
      <select :value="from?.id" @change="chosen = Number(($event.target as HTMLSelectElement).value)">
        <option v-for="stop in filled" :key="stop.id" :value="stop.id">{{ nameOf(stop.id) }}: {{ stop.label }}</option>
      </select>
    </label>
    <div v-else class="labelled">
      <span>{{ t('from') }}</span>
      <button type="button" class="pick" @click="startPicking((from ?? stops[0]!).id)">{{ from?.label ?? t('choose') }}</button>
    </div>
    <OrsGate />
    <template v-if="orsStatus">
      <fieldset class="segments">
        <legend>{{ t('measure') }}</legend>
        <label><input v-model="type" type="radio" name="range" value="time" /><span>{{ t('time') }}</span></label>
        <label><input v-model="type" type="radio" name="range" value="distance" /><span>{{ t('distance') }}</span></label>
      </fieldset>
      <div class="pair">
        <label class="labelled">
          <span>{{ t(type === 'time' ? 'minutes' : 'kilometres') }}</span>
          <input v-model.number="amount[type]" type="number" inputmode="decimal" min="0.1" max="1000" step="any" required />
        </label>
        <label class="labelled">
          <span>{{ t('rings') }}</span>
          <select v-model.number="rings"><option v-for="n in 5" :key="n">{{ n }}</option></select>
        </label>
      </div>
      <p v-if="rings > 1" class="hint">{{ t('ringsHint') }}</p>
      <button type="submit" class="primary" :disabled="!from || running || !valid">{{ t(running ? 'calculating' : 'calculate') }}</button>
      <div ref="result" aria-live="polite">
        <p v-if="!from" class="hint">{{ t('needPoint') }}</p>
        <p v-if="slow" class="busy">{{ t('slow') }}</p>
        <OrsFailure v-if="failure" :failure="failure" @retry="calculate" />
        <ul v-if="isochrones.length" class="legend">
          <li v-for="(area, index) in isochrones" :key="index"><i :class="`area-${index % 5}`" />{{ format(area.value) }}</li>
        </ul>
      </div>
    </template>
  </form>
</template>
