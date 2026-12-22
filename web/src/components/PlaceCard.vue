<script setup lang="ts">
import { computed, ref, shallowRef, watch } from 'vue'
import { copy } from '../lib/clipboard.ts'
import { distance, formatPoint } from '../lib/geo.ts'
import { parseHits, reverseUrl, type Hit } from '../lib/geocoders.ts'
import { fetchJson } from '../lib/http.ts'
import { formatDistance, t } from '../lib/i18n.ts'
import { useTask } from '../lib/task.ts'
import { SERVICE_NAMES, type Geocoder } from '../lib/types.ts'
import { availableEngine, config, near, place, placeAs, saved, type Place } from '../state.ts'
import Icon from './Icon.vue'
import Notice from './Notice.vue'

const props = defineProps<{ place: Place }>()

const chosen = ref<Geocoder>(saved.engine === 'photon' ? 'photon' : 'nominatim')
const engine = computed({ get: () => availableEngine(chosen.value), set: (value) => (chosen.value = value) })
const { running, slow, failure, run, cancel } = useTask()
const found = shallowRef<{ hit: Hit | null; ms: number } | null>(null)

const hit = computed(() => props.place.hit ?? found.value?.hit ?? null)
const away = computed(() => (hit.value && !props.place.hit ? distance(props.place.point, hit.value) : 0))
// Name of the stop. Something far away (a whole country, say) does not name this point
const label = computed(() => (away.value < 500 ? (hit.value?.name ?? '') : ''))

function lookUp(): void {
  found.value = null
  if (props.place.hit) return cancel()
  void run(async (signal) => {
    const url = reverseUrl(engine.value, config.value.api[engine.value], props.place.point, near.value?.zoom ?? 17)
    const { data, ms } = await fetchJson(engine.value, url, { signal })
    found.value = { hit: parseHits(engine.value, data)[0] ?? null, ms }
  })
}
const close = () => void (place.value = null)
watch([() => props.place, engine], lookUp, { immediate: true })
</script>

<template>
  <section class="place" :aria-label="formatPoint(props.place.point)">
    <header class="row">
      <button type="button" class="bare coordinates" :title="t('copy')" @click="copy(formatPoint(props.place.point))">
        {{ formatPoint(props.place.point) }}<Icon name="copy" />
      </button>
      <button type="button" class="bare end" :aria-label="t('close')" @click="close"><Icon name="close" /></button>
    </header>

    <div aria-live="polite">
      <p v-if="running">{{ t(slow ? 'slow' : 'askingWhat') }}</p>
      <template v-else-if="hit">
        <h2>{{ hit.name || formatPoint(hit) }}</h2>
        <p>{{ hit.detail }}</p>
        <p class="facts">
          <code v-if="hit.kind">{{ hit.kind }}</code>
          <span v-if="away >= 1">{{ t('away', { distance: formatDistance(away) }) }}</span>
          <a v-if="hit.osm" :href="`https://www.openstreetmap.org/${hit.osm.type}/${hit.osm.id}`" target="_blank" rel="noopener noreferrer">{{ t('osmObject') }}</a>
        </p>
      </template>
      <p v-else-if="found">{{ t('nothingHere', { engine: SERVICE_NAMES[engine] }) }}</p>
      <Notice v-if="failure" :failure="failure" :service="SERVICE_NAMES[engine]" @retry="lookUp" />
    </div>

    <div class="actions">
      <button type="button" @click="placeAs('from', props.place.point, label)">{{ t('fromHere') }}</button>
      <button type="button" @click="placeAs('to', props.place.point, label)">{{ t('toHere') }}</button>
      <button type="button" @click="placeAs('stop', props.place.point, label)">{{ t('asStop') }}</button>
    </div>

    <fieldset v-if="!props.place.hit" class="segments">
      <legend class="offscreen">{{ t('engine') }}</legend>
      <label v-for="name in (['nominatim', 'photon'] as const)" :key="name">
        <input v-model="engine" type="radio" name="reverse" :value="name" />
        <span>{{ SERVICE_NAMES[name] }}</span>
      </label>
    </fieldset>
  </section>
</template>
