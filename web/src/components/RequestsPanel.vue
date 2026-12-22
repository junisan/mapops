<script setup lang="ts">
import { computed, reactive, ref, shallowRef, useTemplateRef, watch } from 'vue'
import { parseAddress } from '../lib/address.ts'
import { copy } from '../lib/clipboard.ts'
import { toCurl } from '../lib/curl.ts'
import { examples } from '../lib/examples.ts'
import { parseJson } from '../lib/failure.ts'
import { exchange, exchanges, headersFor, type Exchange } from '../lib/http.ts'
import { t } from '../lib/i18n.ts'
import { formatJson } from '../lib/json.ts'
import { profile } from '../lib/profile.ts'
import { reveal } from '../lib/reveal.ts'
import { useTask } from '../lib/task.ts'
import { SERVICE_NAMES, SERVICES } from '../lib/types.ts'
import { config, filled, near, sheet } from '../state.ts'
import Icon from './Icon.vue'
import Notice from './Notice.vue'

const SHOWN = 60_000

const form = reactive({ method: 'GET', url: '', body: '' })
const editing = ref(false)
const top = useTemplateRef('top')
const result = useTemplateRef('result')
watch(editing, () => reveal(top))
const example = ref('')
const answer = shallowRef<Exchange | null>(null)
const { running, slow, run } = useTask()

const templates = computed(() => {
  const { lat, lon } = near.value ?? { lat: 0, lon: 0 }
  const [a, b] = filled.value.map(({ point }) => point)
  return examples(
    config.value.api,
    [a ?? { lat, lon }, b ?? { lat: Math.min(90, lat + 0.005), lon: Math.min(180, lon + 0.005) }],
    profile.value?.name ?? 'driving-car',
  )
})
const address = computed(() => parseAddress(form.url, location.origin, config.value.api))
const prefixes = computed(() => SERVICES.map((service) => `${config.value.api[service]}/`).join(', '))
const body = computed(() => (form.method === 'POST' ? form.body : null))
const badBody = computed(() => body.value !== null && parseJson(body.value) === undefined)
const curl = computed(() =>
  address.value &&
  toCurl({
    method: form.method,
    url: location.origin + address.value.url,
    headers: headersFor(address.value.service, body.value),
    body: body.value,
  }),
)
const formatted = computed(() => formatJson(answer.value?.text ?? ''))

function open(item: Exchange): void {
  Object.assign(form, { method: item.method, url: item.url, body: item.body === null ? '' : formatJson(item.body) })
  answer.value = item
  example.value = ''
  editing.value = true
  sheet.value = 'full'
}

function create(): void {
  example.value = templates.value[0]!.name
  useExample()
  editing.value = true
  sheet.value = 'full'
}

function useExample(): void {
  const found = templates.value.find(({ name }) => name === example.value)
  if (!found) return
  Object.assign(form, { method: found.method, url: found.url, body: found.body })
  answer.value = null
}

function send(): void {
  const target = address.value
  if (!target) return
  void run(async (signal) => {
    answer.value = null
    answer.value = await exchange(target.service, target.url, { method: form.method, body: body.value, signal, json: false })
    void reveal(result, 'start')
  })
}

const size = (text: string) => `${(new Blob([text]).size / 1024).toFixed(1)} kB`
</script>

<template>
  <div v-if="!editing">
    <button type="button" class="primary" @click="create"><Icon name="plus" />{{ t('newRequest') }}</button>
    <p v-if="!exchanges.length" class="hint">{{ t('requestsHint') }}</p>
    <ol class="exchanges">
      <li v-for="item in exchanges" :key="item.id">
        <button type="button" @click="open(item)">
          <span class="status" :class="{ bad: item.failure }">{{ item.status ?? '—' }}</span>
          <span class="what"><strong>{{ item.method }} {{ SERVICE_NAMES[item.service] }}</strong><code>{{ item.url }}</code></span>
          <small>{{ item.ms }} ms</small>
        </button>
      </li>
    </ol>
  </div>

  <form v-else @submit.prevent="send">
    <div ref="top" class="row">
      <button type="button" class="quiet" @click="editing = false"><Icon name="back" />{{ t('requests') }}</button>
    </div>
    <label class="labelled">
      <span>{{ t('example') }}</span>
      <select v-model="example" @change="useExample">
        <option value="" disabled>{{ t('choose') }}</option>
        <option v-for="{ name } in templates" :key="name">{{ name }}</option>
      </select>
    </label>
    <label class="labelled">
      <span>{{ t('method') }}</span>
      <select v-model="form.method"><option>GET</option><option>POST</option></select>
    </label>
    <label class="stacked">
      <span>{{ t('address') }}</span>
      <textarea v-model="form.url" class="code" rows="2" spellcheck="false" autocapitalize="off" autocomplete="off" @keydown.enter.prevent="send" />
    </label>
    <p v-if="!address" class="notice" role="alert">{{ t('badAddress', { prefixes }) }}</p>
    <label v-if="form.method === 'POST'" class="stacked">
      <span>{{ t('body') }}</span>
      <textarea v-model="form.body" class="code" rows="9" spellcheck="false" autocapitalize="off" autocomplete="off" />
    </label>
    <p v-if="badBody" class="notice">{{ t('badBody') }}</p>
    <div class="row">
      <button type="submit" class="primary" :disabled="!address || running">{{ t(running ? 'sending' : 'send') }}</button>
      <button type="button" :disabled="!curl" @click="curl && copy(curl)"><Icon name="copy" />{{ t('copyCurl') }}</button>
    </div>

    <section ref="result" aria-live="polite">
      <p v-if="slow" class="busy">{{ t('slow') }}</p>
      <template v-if="answer">
        <h2 class="heading">
          <span class="status" :class="{ bad: answer.failure }">{{ answer.status ?? t('noAnswer') }}</span>{{ t('response') }}
          <small>{{ answer.ms }} ms, {{ size(answer.text) }}</small>
        </h2>
        <Notice v-if="answer.failure" :failure="answer.failure" :service="SERVICE_NAMES[answer.service]" @retry="send" />
        <button type="button" :disabled="!answer.text" @click="copy(answer.text)"><Icon name="copy" />{{ t('copyResponse') }}</button>
        <pre tabindex="0" class="code">{{ formatted.slice(0, SHOWN) || t('empty') }}</pre>
        <p v-if="formatted.length > SHOWN" class="hint">{{ t('cut') }}</p>
      </template>
    </section>
  </form>
</template>
