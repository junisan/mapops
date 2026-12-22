<script lang="ts">
const PATHS = {
  search: 'M10.5 4a6.5 6.5 0 1 0 0 13 6.5 6.5 0 0 0 0-13ZM15.3 15.3 20 20',
  route: 'M6 19c0-9 12-5 12-14M6 21a2 2 0 1 0 0-4 2 2 0 0 0 0 4ZM18 7a2 2 0 1 0 0-4 2 2 0 0 0 0 4Z',
  reach: 'M12 13a1 1 0 1 0 0-2 1 1 0 0 0 0 2ZM12 17a5 5 0 1 0 0-10 5 5 0 0 0 0 10ZM12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18Z',
  matrix: 'M4 4h16v16H4ZM4 9.5h16M9.5 4v16M4 14.7h16M14.7 4v16',
  requests: 'm5 7 5 5-5 5M12.5 18H19',
  locate: 'M12 16a4 4 0 1 0 0-8 4 4 0 0 0 0 8ZM12 2v4M12 18v4M2 12h4M18 12h4',
  plus: 'M12 5v14M5 12h14',
  minus: 'M5 12h14',
  close: 'm6 6 12 12M18 6 6 18',
  back: 'm14 6-6 6 6 6',
  up: 'm6 14 6-6 6 6',
  down: 'm6 10 6 6 6-6',
  copy: 'M9 9h11v11H9ZM15 9V4H4v11h5',
  swap: 'M8 4v15M4.5 7.5 8 4l3.5 3.5M16 20V5M12.5 16.5 16 20l3.5-3.5',
  ok: 'm5 12.5 4.5 4.5L19 7.5',
} as const
export type IconName = keyof typeof PATHS
</script>

<script setup lang="ts">
defineProps<{ name: IconName }>()
</script>

<template>
  <svg class="icon" viewBox="0 0 24 24" aria-hidden="true"><path :d="PATHS[name]" /></svg>
</template>
