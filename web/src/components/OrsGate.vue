<script setup lang="ts">
import { profileLabel, t } from '../lib/i18n.ts'
import { profile } from '../lib/profile.ts'
import { checkServices, orsStatus, saved, services } from '../state.ts'
import Notice from './Notice.vue'
</script>

<template>
  <!-- What the three ORS sections share: is it there?, and the profile -->
  <template v-if="orsStatus">
    <label class="labelled">
      <span>{{ t('profile') }}</span>
      <select :value="profile?.name" @change="saved.profile = ($event.target as HTMLSelectElement).value">
        <option v-for="{ name } in orsStatus.profiles" :key="name" :value="name">{{ profileLabel(name) }}</option>
      </select>
    </label>
  </template>
  <p v-else-if="services.ors.state === 'checking'" class="hint">{{ t('checking') }}</p>
  <Notice v-else-if="services.ors.failure" :failure="services.ors.failure" service="openrouteservice" @retry="checkServices" />
  <div v-else class="notice" role="alert">
    <p>{{ t('startingError', { service: 'openrouteservice' }) }}</p>
    <button type="button" class="quiet" @click="checkServices">{{ t('retry') }}</button>
  </div>
</template>
