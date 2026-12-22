<script setup lang="ts">
import { computed, onScopeDispose, ref, watch } from 'vue'
import { fetchJson } from '../lib/http.ts'
import { formatDistance, formatDuration, t } from '../lib/i18n.ts'
import { directionsBody, parseRoute, pickLanguage, PREFERENCES, type Preference, type Step } from '../lib/ors.ts'
import { profile, routeLimits } from '../lib/profile.ts'
import { useTask } from '../lib/task.ts'
import { config, filled, focus, letter, orsStatus, route, stops, tab } from '../state.ts'
import OrsFailure from './OrsFailure.vue'
import OrsGate from './OrsGate.vue'
import StopList from './StopList.vue'

const preference = ref<Preference>('recommended')
const { running, slow, failure, run, cancel } = useTask()
const nothing = ref(false)

function calculate(): void {
  route.value = null
  nothing.value = false
  failure.value = null
  const name = profile.value?.name
  if (filled.value.length < 2 || !name) return cancel()
  void run(async (signal) => {
    const language = pickLanguage(navigator.languages, orsStatus.value?.languages ?? [])
    const body = directionsBody(filled.value.map(({ point }) => point), preference.value, language)
    const { data } = await fetchJson('ors', `${config.value.api.ors}/v2/directions/${name}/geojson`, { body, signal })
    route.value = parseRoute(data)
    nothing.value = !route.value
    if (route.value?.bounds) focus.value = { bounds: route.value.bounds }
  })
}

// By itself when something changes: on a phone, one tap less each time
const request = computed(() => JSON.stringify([filled.value.map(({ point }) => point), preference.value, profile.value?.name]))
let last = ''
let timer: ReturnType<typeof setTimeout> | undefined
onScopeDispose(() => clearTimeout(timer))
watch([request, tab], () => {
  if (tab.value !== 'route' || request.value === last) return
  last = request.value
  // What is on the map is of before. Several quick changes are one request
  cancel()
  route.value = null
  clearTimeout(timer)
  timer = setTimeout(calculate, 300)
}, { immediate: true })

const legName = (index: number): string => {
  const at = (n: number) => letter(stops.value.findIndex(({ id }) => id === filled.value[n]?.id))
  return t('leg', { from: at(index), to: at(index + 1) })
}
const goTo = (step: Step) => step.at && (focus.value = { point: step.at, zoom: 17 })
</script>

<template>
  <div>
    <StopList :max="profile?.maxPoints" />
    <div aria-live="polite">
      <p v-if="running" class="busy">{{ t(slow ? 'slow' : 'calculating') }}</p>
      <OrsFailure v-if="failure" :failure="failure" @retry="calculate" />
      <p v-if="nothing" class="notice">{{ t('noRoute') }}</p>
      <dl v-if="route" class="summary">
        <div><dt>{{ t('time') }}</dt><dd>{{ formatDuration(route.duration) }}</dd></div>
        <div><dt>{{ t('distance') }}</dt><dd>{{ formatDistance(route.distance) }}</dd></div>
      </dl>
    </div>
    <OrsGate />
    <template v-if="orsStatus">
      <fieldset class="segments">
        <legend>{{ t('preference') }}</legend>
        <label v-for="option in PREFERENCES" :key="option">
          <input v-model="preference" type="radio" name="preference" :value="option" /><span>{{ t(option) }}</span>
        </label>
      </fieldset>
      <p v-if="!route && !running && !failure && filled.length < 2" class="hint">{{ t('routeHint') }}</p>
      <template v-if="route">
        <p v-for="warning in route.warnings" :key="warning" class="notice">{{ warning }}</p>
        <section v-for="(leg, index) in route.legs" :key="index" :aria-label="t('instructions')">
          <h2 class="heading">
            {{ route.legs.length > 1 ? legName(index) : t('instructions') }}
            <small v-if="route.legs.length > 1">{{ formatDuration(leg.duration) }}, {{ formatDistance(leg.distance) }}</small>
          </h2>
          <ol class="steps">
            <li v-for="(step, number) in leg.steps" :key="number">
              <button type="button" @click="goTo(step)">
                <span>{{ step.text }}</span><small v-if="step.distance">{{ formatDistance(step.distance) }}</small>
              </button>
            </li>
          </ol>
        </section>
      </template>
      <p v-if="routeLimits" class="hint">{{ routeLimits }}</p>
    </template>
  </div>
</template>
