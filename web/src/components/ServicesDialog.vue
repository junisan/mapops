<script setup lang="ts">
import { useTemplateRef } from 'vue'
import { describe, formatDate, t } from '../lib/i18n.ts'
import { SERVICE_NAMES, SERVICES } from '../lib/types.ts'
import { checkServices, config, configProblems, services } from '../state.ts'
import Icon from './Icon.vue'

const dialog = useTemplateRef('dialog')
defineExpose({ open: () => dialog.value?.showModal() })

const tilesHost = () => (config.value.tiles ? new URL(config.value.tiles.url.replace('{s}', 'a').replace(/[{}]/g, ''), location.origin).host : '')
</script>

<template>
  <!-- A click on the dialog itself, and not on its content, is on the backdrop -->
  <dialog ref="dialog" aria-labelledby="services-title" @click.self="dialog?.close()">
    <div class="dialog">
      <header class="row">
        <h2 id="services-title">{{ t('services') }}</h2>
        <button type="button" class="bare end" :aria-label="t('close')" @click="dialog?.close()"><Icon name="close" /></button>
      </header>
      <ul class="services" aria-live="polite">
        <li v-for="service in SERVICES" :key="service">
          <i class="dot" :class="services[service].state" />
          <div>
            <strong>{{ SERVICE_NAMES[service] }}</strong>
            <span>{{ t(services[service].state) }}</span>
            <small v-if="services[service].state === 'up'">
              {{ [services[service].version && t('version', { version: services[service].version }), formatDate(services[service].date) && t('mapDate', { date: formatDate(services[service].date) })].filter(Boolean).join(', ') }}
            </small>
            <small v-else-if="services[service].failure">{{ services[service].failure!.kind === 'down' ? t('downHint') : describe(services[service].failure!, SERVICE_NAMES[service]) }}</small>
          </div>
        </li>
      </ul>
      <button type="button" @click="checkServices">{{ t('checkAgain') }}</button>
      <p v-if="configProblems.length" class="notice">{{ t('configProblems', { names: configProblems.join(', ') }) }}</p>
      <h3>{{ t('privacy') }}</h3>
      <p>{{ config.tiles ? t('privacyTiles', { host: tilesHost() }) : t('privacyNoTiles') }}</p>
      <p>{{ t('privacyLocal') }}</p>
      <h3>{{ t('about') }}</h3>
      <p>
        MapOps, GPL-3.0.
        <a href="https://github.com/junisan/mapops" target="_blank" rel="noopener noreferrer">{{ t('source') }}</a>.
        <a href="./licenses.txt" target="_blank">{{ t('licences') }}</a>.
      </p>
    </div>
  </dialog>
</template>
