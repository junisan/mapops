<script setup lang="ts">
import { computed, nextTick, onScopeDispose, ref, shallowRef, useTemplateRef, watch } from 'vue'
import { boundsOf, formatPoint, parsePoint } from '../lib/geo.ts'
import { parseHits, searchUrl, type Hit } from '../lib/geocoders.ts'
import { fetchJson } from '../lib/http.ts'
import { t } from '../lib/i18n.ts'
import { wide } from '../lib/layout.ts'
import { locate, locating } from '../lib/location.ts'
import { useTask } from '../lib/task.ts'
import { SERVICE_NAMES, type Geocoder } from '../lib/types.ts'
import {
  activeHit, availableEngine, config, focus, hits, near, openPlace, picking, saved, services, setStop,
  sheet, stopName, stopPicking, stops,
} from '../state.ts'
import Icon from './Icon.vue'
import Notice from './Notice.vue'

const text = ref('')
const input = useTemplateRef('input')

const engines = { photon: useSearch('photon'), nominatim: useSearch('nominatim') }

function useSearch(engine: Geocoder) {
  const task = useTask()
  const answer = shallowRef<{ list: Hit[]; ms: number } | null>(null)
  function clear(): void {
    task.cancel()
    task.failure.value = null
    answer.value = null
  }
  async function ask(q: string): Promise<void> {
    await task.run(async (signal) => {
      const around = near.value && near.value.zoom >= 6 ? near.value : null
      const { data, ms } = await fetchJson(engine, searchUrl(engine, config.value.api[engine], q, around), { signal })
      answer.value = { list: parseHits(engine, data), ms }
    })
    if (answer.value || task.failure.value) void showResults()
  }
  return { ...task, answer, clear, ask }
}

/** The ones to show, in order. A service that is not there gives way to the other. */
const asked = computed<Geocoder[]>(() => {
  if (saved.engine === 'compare') return ['photon', 'nominatim']
  return [availableEngine(saved.engine)]
})
const completes = computed(() => asked.value.includes('photon') && services.photon.state !== 'down')
const hint = computed(() => {
  if (saved.engine === 'compare') return t('hintCompare')
  return t(asked.value[0] === 'photon' ? 'hintPhoton' : 'hintNominatim')
})
const typedPoint = computed(() => parsePoint(text.value))
const pickingName = computed(() => stopName(stops.value.findIndex((stop) => stop.id === picking.value)))

let timer: ReturnType<typeof setTimeout> | undefined
onScopeDispose(() => clearTimeout(timer))

function typed(): void {
  clearTimeout(timer)
  engines.nominatim.clear()
  const q = text.value.trim()
  if (q.length < 2 || typedPoint.value || !completes.value) {
    engines.photon.clear()
    return
  }
  timer = setTimeout(() => void engines.photon.ask(q), 250)
}

const form = useTemplateRef('form')
const results = useTemplateRef('results')

/**
 * On a phone, takes the results up to the search box, which stays in sight.
 * Twice: the panel may be changing its height, and then there is more to scroll.
 */
async function showResults(): Promise<void> {
  if (wide.value) return
  await nextTick()
  const scroll = () => {
    const panel = form.value?.closest('.content')
    if (!panel || !results.value || !form.value) return
    panel.scrollTop += results.value.getBoundingClientRect().top - panel.getBoundingClientRect().top - form.value.offsetHeight
  }
  scroll()
  setTimeout(scroll, 260)
}

async function submit(): Promise<void> {
  clearTimeout(timer)
  const q = text.value.trim()
  if (typedPoint.value) return choosePoint()
  if (!q) return
  // Hides the keyboard of the phone, which covers the results
  input.value?.blur()
  sheet.value = 'half'
  await Promise.all(asked.value.map((engine) => engines[engine].ask(q)))
  const all = asked.value.flatMap((engine) => engines[engine].answer.value?.list ?? [])
  const bounds = boundsOf(all)
  if (bounds) focus.value = { bounds }
}

function choosePoint(): void {
  const point = typedPoint.value
  if (!point) return
  input.value?.blur()
  openPlace(point)
  focus.value = { point }
}

function choose(hit: Hit): void {
  activeHit.value = hit
  openPlace(hit, hit)
  focus.value = hit.bounds ? { bounds: hit.bounds } : { point: hit }
}

function clear(): void {
  text.value = ''
  typed()
  input.value?.focus()
}

watch(() => saved.engine, () => {
  engines.photon.clear()
  engines.nominatim.clear()
  typed()
})

watch([engines.photon.answer, engines.nominatim.answer, asked], () => {
  hits.value = asked.value.map((engine) => ({ engine, list: engines[engine].answer.value?.list ?? [] }))
})

// A new stop is a new search
watch(picking, (id) => {
  if (id === null) return
  text.value = ''
  typed()
}, { immediate: true })

async function pickLocation(): Promise<void> {
  const id = picking.value
  const point = await locate()
  if (point && id !== null) setStop(id, point, t('myLocation'))
}
</script>

<template>
  <div>
    <div v-if="picking !== null" class="picking" role="status">
      <p>{{ t(locating ? 'locating' : 'choosing', { stop: pickingName }) }}</p>
      <button type="button" class="bare" :disabled="locating" :aria-label="t('useLocation')" :title="t('useLocation')" @click="pickLocation"><Icon name="locate" /></button>
      <button type="button" class="bare" :aria-label="t('cancel')" :title="t('cancel')" @click="stopPicking"><Icon name="close" /></button>
    </div>

    <form ref="form" class="search" role="search" @submit.prevent="submit">
      <div class="field">
        <input
          ref="input" v-model="text" type="text" inputmode="search" enterkeyhint="search" maxlength="200"
          autocomplete="off" autocapitalize="off" spellcheck="false"
          :aria-label="t('searchLabel')" :placeholder="t('searchPlaceholder')"
          @input="typed" @focus="sheet = 'full'"
        />
        <button v-if="text" type="button" class="bare" :aria-label="t('clear')" @click="clear"><Icon name="close" /></button>
      </div>
      <button type="submit" class="primary" :aria-label="t('search')"><Icon name="search" /></button>
    </form>

    <fieldset class="segments">
      <legend class="offscreen">{{ t('engine') }}</legend>
      <label v-for="engine in (['photon', 'nominatim', 'compare'] as const)" :key="engine">
        <input v-model="saved.engine" type="radio" name="engine" :value="engine" />
        <span>{{ engine === 'compare' ? t('compare') : SERVICE_NAMES[engine] }}</span>
      </label>
    </fieldset>

    <button v-if="typedPoint" type="button" class="result" @click="choosePoint">
      <span class="badge"><Icon name="locate" /></span>
      <span><strong>{{ formatPoint(typedPoint) }}</strong><small>{{ t('coordinates') }}</small></span>
    </button>

    <div ref="results" class="answers" :class="{ compare: asked.length > 1 }">
      <section v-for="engine in asked" :key="engine" :aria-label="SERVICE_NAMES[engine]" aria-live="polite">
        <template v-if="engines[engine].running.value || engines[engine].failure.value || engines[engine].answer.value">
          <h2 class="heading">
            <i class="mark" :class="engine" />{{ SERVICE_NAMES[engine] }}
            <small v-if="engines[engine].running.value">{{ t(engines[engine].slow.value ? 'slow' : 'searching') }}</small>
            <small v-else-if="engines[engine].answer.value && !engines[engine].failure.value">{{ t('resultsIn', { count: engines[engine].answer.value!.list.length, ms: engines[engine].answer.value!.ms }) }}</small>
          </h2>
          <Notice
            v-if="engines[engine].failure.value" :failure="engines[engine].failure.value!" :service="SERVICE_NAMES[engine]"
            @retry="engines[engine].ask(text.trim())"
          />
          <template v-else-if="engines[engine].answer.value">
            <p v-if="!engines[engine].answer.value!.list.length && !engines[engine].running.value">{{ t('noResults') }}</p>
            <ol class="results">
              <li v-for="(hit, index) in engines[engine].answer.value!.list" :key="index">
                <button type="button" class="result" @click="choose(hit)">
                  <span class="badge" :class="engine">{{ index + 1 }}</span>
                  <span><strong>{{ hit.name || formatPoint(hit) }}</strong> <code v-if="hit.kind">{{ hit.kind }}</code><small>{{ hit.detail }}</small></span>
                </button>
              </li>
            </ol>
          </template>
        </template>
      </section>
    </div>
    <p v-if="!asked.some((engine) => engines[engine].running.value || engines[engine].failure.value || engines[engine].answer.value) && !typedPoint" class="hint">{{ hint }}</p>
  </div>
</template>
