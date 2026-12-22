<script setup lang="ts">
import { computed, ref, shallowRef, useTemplateRef, watch } from 'vue'
import { fetchJson } from '../lib/http.ts'
import { formatDistance, formatDuration, t } from '../lib/i18n.ts'
import { matrixBody, parseMatrix, type Matrix } from '../lib/ors.ts'
import { profile } from '../lib/profile.ts'
import { reveal } from '../lib/reveal.ts'
import { useTask } from '../lib/task.ts'
import { config, filled, letter, orsStatus, stops } from '../state.ts'
import OrsFailure from './OrsFailure.vue'
import OrsGate from './OrsGate.vue'
import StopList from './StopList.vue'

const { running, slow, failure, run, cancel } = useTask()
const matrix = shallowRef<Matrix | null>(null)
const result = useTemplateRef('result')
const show = ref<'durations' | 'distances'>('durations')
const letters = computed(() => filled.value.map(({ id }) => letter(stops.value.findIndex((stop) => stop.id === id))))

function calculate(): void {
  const name = profile.value?.name
  if (filled.value.length < 2 || !name) return
  matrix.value = null
  void run(async (signal) => {
    const body = matrixBody(filled.value.map(({ point }) => point))
    const { data } = await fetchJson('ors', `${config.value.api.ors}/v2/matrix/${name}`, { body, signal })
    matrix.value = parseMatrix(data)
    void reveal(result)
  })
}

watch(() => JSON.stringify([filled.value.map(({ point }) => point), profile.value?.name]), () => {
  cancel()
  failure.value = null
  matrix.value = null
})

const cell = (value: number | null) => {
  if (value === null) return t('noWay')
  return show.value === 'durations' ? formatDuration(value) : formatDistance(value)
}
</script>

<template>
  <div>
    <p class="hint">{{ t('matrixHint') }}</p>
    <StopList />
    <OrsGate />
    <template v-if="orsStatus">
      <button type="button" class="primary" :disabled="filled.length < 2 || running" @click="calculate">{{ t(running ? 'calculating' : 'calculate') }}</button>
      <p v-if="slow" class="busy">{{ t('slow') }}</p>
      <OrsFailure v-if="failure" :failure="failure" @retry="calculate" />
      <template v-if="matrix">
        <fieldset class="segments">
          <legend class="offscreen">{{ t('measure') }}</legend>
          <label><input v-model="show" type="radio" name="matrix" value="durations" /><span>{{ t('time') }}</span></label>
          <label><input v-model="show" type="radio" name="matrix" value="distances" /><span>{{ t('distance') }}</span></label>
        </fieldset>
        <div ref="result" class="table" tabindex="0" role="region" :aria-label="t('matrix')">
          <table>
            <thead><tr><td><span class="offscreen">{{ t('matrixCorner') }}</span></td><th v-for="(to, index) in letters" :key="index" scope="col">{{ to }}</th></tr></thead>
            <tbody>
              <tr v-for="(row, index) in matrix[show]" :key="index">
                <th scope="row">{{ letters[index] }}</th>
                <td v-for="(value, column) in row" :key="column" :class="{ muted: value === null || column === index }">{{ cell(value) }}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </template>
    </template>
  </div>
</template>
