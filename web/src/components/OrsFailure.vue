<script setup lang="ts">
import { computed } from 'vue'
import type { Failure } from '../lib/failure.ts'
import { t } from '../lib/i18n.ts'
import { pointInError } from '../lib/ors.ts'
import { filled, stopName, stops } from '../state.ts'
import Notice from './Notice.vue'

const props = defineProps<{ failure: Failure }>()
defineEmits<{ retry: [] }>()

/** ORS counts the points it got, from 0; people see stops with a name. */
const stop = computed(() => {
  const index = pointInError(props.failure.detail)
  const wrong = index === null ? undefined : filled.value[index]
  return wrong ? stopName(stops.value.findIndex(({ id }) => id === wrong.id)) : null
})
</script>

<template>
  <Notice :failure="failure" service="openrouteservice" @retry="$emit('retry')">
    <p v-if="stop"><strong>{{ t('pointProblem', { stop }) }}</strong></p>
  </Notice>
</template>
