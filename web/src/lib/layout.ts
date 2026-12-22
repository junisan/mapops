import { ref } from 'vue'

/** Room for the panel beside the map: a desktop, or a phone on its side. */
const wideScreen = matchMedia('(min-width: 800px), (min-width: 560px) and (max-height: 500px)')

/** false: the panel is a sheet over the bottom of the map. App.vue turns it into a class */
export const wide = ref(wideScreen.matches)
wideScreen.addEventListener('change', () => (wide.value = wideScreen.matches))
