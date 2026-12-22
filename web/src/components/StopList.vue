<script setup lang="ts">
import { t } from '../lib/i18n.ts'
import {
  addEmptyStop, clearStops, filled, focus, letter, moveStop, removeStop, reverseStops, startPicking, stopName, stops,
} from '../state.ts'
import Icon from './Icon.vue'

defineProps<{ max?: number | null }>()
</script>

<template>
  <div>
    <ol class="stops">
      <li v-for="(stop, index) in stops" :key="stop.id">
        <button
          v-if="stop.point" type="button" class="badge stop" :aria-label="t('map')" :title="t('map')"
          @click="focus = { point: stop.point }"
        >{{ letter(index) }}</button>
        <span v-else class="badge stop free">{{ letter(index) }}</span>
        <button type="button" class="stop-name" @click="startPicking(stop.id)">
          <small>{{ stopName(index) }}</small>
          <span :class="{ muted: !stop.point }">{{ stop.label || t('choose') }}</span>
        </button>
        <button v-if="stops.length > 2" type="button" class="bare" :disabled="index === 0" :aria-label="t('moveUp', { stop: stopName(index) })" @click="moveStop(index, -1)"><Icon name="up" /></button>
        <button v-if="stops.length > 2" type="button" class="bare wide-only" :disabled="index === stops.length - 1" :aria-label="t('moveDown', { stop: stopName(index) })" @click="moveStop(index, 1)"><Icon name="down" /></button>
        <button v-if="stop.point || stops.length > 2" type="button" class="bare" :aria-label="t('remove', { stop: stopName(index) })" @click="removeStop(stop.id)"><Icon name="close" /></button>
      </li>
    </ol>
    <div class="row">
      <button type="button" class="quiet" :disabled="!!max && stops.length >= max" @click="addEmptyStop"><Icon name="plus" />{{ t('addStop') }}</button>
      <button type="button" class="quiet" :disabled="!filled.length" @click="reverseStops"><Icon name="swap" />{{ t('reverseStops') }}</button>
      <button type="button" class="quiet" :disabled="!filled.length" @click="clearStops">{{ t('clearStops') }}</button>
    </div>
  </div>
</template>
