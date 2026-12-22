import 'leaflet/dist/leaflet.css'
import './style.css'
import { createApp } from 'vue'
import App from './App.vue'
import { locale } from './lib/i18n.ts'
import { checkServices, loadConfig } from './state.ts'

document.documentElement.lang = locale
await loadConfig()
createApp(App).mount('#app')
void checkServices()
