import vue from '@vitejs/plugin-vue'
import { defineConfig } from 'vite'

export default defineConfig({
  // Relative URLs: the output works at / and under any sub-path
  base: './',
  plugins: [vue({ features: { optionsAPI: false } })],
  build: {
    // The oldest browsers it is meant for, also in the README
    target: ['es2022', 'safari16', 'chrome108', 'firefox115'],
    // Everything as a file: nothing inline that the CSP would have to allow
    assetsInlineLimit: 0,
    modulePreload: { polyfill: false },
    // The licences of what ends up in the bundle must travel with it
    license: { fileName: 'licenses.txt' },
  },
  server: {
    // "npm run dev" against a stack on this machine
    proxy: {
      '/ors': 'http://127.0.0.1:17072',
      '/nominatim': { target: 'http://127.0.0.1:17070', rewrite: (path) => path.replace(/^\/nominatim/, '') },
      '/photon': { target: 'http://127.0.0.1:17071', rewrite: (path) => path.replace(/^\/photon/, '') },
    },
  },
})
