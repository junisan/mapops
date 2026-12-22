<script setup lang="ts">
import type { Failure } from '../lib/failure.ts'
import { describe, t } from '../lib/i18n.ts'

defineProps<{ failure: Failure; service: string }>()
defineEmits<{ retry: [] }>()
</script>

<template>
  <div class="notice" role="alert">
    <p>{{ describe(failure, service) }}</p>
    <slot />
    <p v-if="failure.detail" class="said">{{ failure.detail }}</p>
    <button type="button" class="quiet" @click="$emit('retry')">{{ t('retry') }}</button>
  </div>
</template>
