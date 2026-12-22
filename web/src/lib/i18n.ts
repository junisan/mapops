import type { Failure } from './failure.ts'

const en = {
  search: 'Search',
  route: 'Route',
  reach: 'Reach',
  matrix: 'Matrix',
  requests: 'Requests',
  sections: 'Sections',
  map: 'Map',
  resize: 'Resize the panel',
  zoomIn: 'Zoom in',
  zoomOut: 'Zoom out',
  close: 'Close',
  back: 'Back',
  retry: 'Try again',
  cancel: 'Cancel',

  searchLabel: 'Place, address or coordinates',
  searchPlaceholder: 'Place, address or 42.50, 1.52',
  clear: 'Clear',
  engine: 'Geocoder',
  compare: 'Compare',
  hintPhoton: 'Results appear as you type. You can also tap the map to see what is there.',
  hintNominatim: 'Nominatim does not complete words: write the search and press Search.',
  hintCompare: 'Photon answers as you type. Press Search to ask both and compare.',
  noResults: 'No results.',
  searching: 'Searching…',
  slow: 'Still waiting. The first queries after a restart can be slow.',
  resultsIn: '{count} in {ms} ms',

  coordinates: 'Coordinates',
  askingWhat: 'Looking up this point…',
  nothingHere: '{engine} knows nothing around this point.',
  away: '{distance} from the point',
  fromHere: 'From here',
  toHere: 'To here',
  addStop: 'Add stop',
  asStop: 'Add stop',
  copy: 'Copy',
  copied: 'Copied',
  copyFailed: 'The browser did not allow copying',
  osmObject: 'See it on openstreetmap.org',

  start: 'Start',
  end: 'End',
  stop: 'Stop {letter}',
  choose: 'Choose…',
  choosing: 'Choosing {stop}: search, or tap the map.',
  useLocation: 'Use my location',
  myLocation: 'My location',
  locating: 'Locating…',
  moveUp: 'Move {stop} up',
  moveDown: 'Move {stop} down',
  remove: 'Remove {stop}',
  reverseStops: 'Reverse',
  clearStops: 'Clear',
  profile: 'Profile',
  preference: 'Preference',
  recommended: 'Recommended',
  fastest: 'Fastest',
  shortest: 'Shortest',
  limits: 'This server allows up to {limits}.',
  limitDistance: '{distance} per route',
  limitPoints: '{count} points',
  and: ' and ',
  calculate: 'Calculate',
  calculating: 'Calculating…',
  routeHint: 'Choose a start and an end: tap a row here, or tap the map.',
  noRoute: 'The answer brings no route.',
  distance: 'Distance',
  time: 'Time',
  instructions: 'Instructions',
  leg: '{from} to {to}',
  pointProblem: 'Check {stop}.',

  reachHint: 'The area you can get to from one point.',
  from: 'From',
  measure: 'Measure',
  minutes: 'Minutes',
  kilometres: 'Kilometres',
  rings: 'Rings',
  ringsHint: 'More than one ring needs maximum_intervals in ors-config.yml.',
  needPoint: 'Choose a point first.',
  matrixHint: 'Distance and time between all the points. It needs at least two.',
  matrixCorner: 'From, to',
  noWay: 'no way',

  requestsHint: 'What this app asks the services is listed here. Nothing yet.',
  newRequest: 'New request',
  example: 'Example',
  method: 'Method',
  address: 'Address',
  body: 'Body',
  send: 'Send',
  sending: 'Sending…',
  response: 'Response',
  copyCurl: 'Copy as curl',
  copyResponse: 'Copy response',
  empty: '(empty)',
  cut: 'Only the beginning is shown. “Copy response” takes all of it.',
  badAddress: 'The address must be on this site and start with {prefixes}.',
  badBody: 'The body is not valid JSON. You can send it anyway.',
  noAnswer: 'No answer',

  services: 'Services',
  checkAgain: 'Check again',
  checking: 'Checking…',
  up: 'Working',
  starting: 'Starting, not ready yet',
  down: 'Not available',
  mapDate: 'map of {date}',
  version: 'version {version}',
  downHint: 'It may be stopped, or not part of this installation. The other services do not need it.',
  configProblems: 'config.json has values that are not valid, and they were ignored: {names}.',
  privacy: 'Privacy',
  privacyLocal: 'This browser keeps the last map view, the geocoder and the profile. Nothing else.',
  privacyTiles:
    'The background map comes from {host}, which sees your IP address, the address of this site and the area you look at. Your searches and routes only go to this site.',
  privacyNoTiles: 'There is no background map, so nothing goes to other sites.',
  licences: 'Licences',
  source: 'Source code',
  about: 'About',
  mapData: 'Map data',

  tilesFailed: 'The background map does not load. Everything else works.',
  locationInsecure: 'Location needs HTTPS (or localhost), and this page was opened without it.',
  locationDenied: 'The browser denied the location. Allow it for this site in the browser settings.',
  locationFailed: 'The device could not find its location. Try again outdoors, or tap the map.',

  offline: 'No connection. Check the network and try again.',
  network: 'The server does not answer. Check the connection and that you are on the right network or VPN.',
  timeout: '{service} took too long. Try again: the first queries are the slowest.',
  forbidden: 'The server does not let you in ({status}). Check that you are on an allowed network.',
  missing: 'The web server does not publish this address (404). Check its configuration and config.json.',
  busy: 'Too many requests in a short time. Wait a few seconds and try again.',
  downError: '{service} is not available ({status}). It may be stopped, or not installed here.',
  startingError: '{service} is starting. Try again in a moment.',
  refused: '{service} rejected the request.',
  broken: '{service} failed ({status}).',
  unexpected: 'The answer does not come from {service}. Check the addresses in config.json.',
  ors2004: 'The route is over the limits of this server.',
  ors2009: 'There is no way to connect these points with this profile.',
  ors2010: 'One of the points has no road or path nearby for this profile.',
  ors3004: 'The range is over the limit of this server.',
  ors3012: 'This server does not allow so many rings.',
  ors6004: 'There are too many points for this server.',
  orsOutside: 'One of the points is outside the map of this server.',
}

export type Key = keyof typeof en

const es: Record<Key, string> = {
  search: 'Buscar',
  route: 'Ruta',
  reach: 'Alcance',
  matrix: 'Matriz',
  requests: 'Peticiones',
  sections: 'Secciones',
  map: 'Mapa',
  resize: 'Cambiar el tamaño del panel',
  zoomIn: 'Acercar',
  zoomOut: 'Alejar',
  close: 'Cerrar',
  back: 'Volver',
  retry: 'Reintentar',
  cancel: 'Cancelar',

  searchLabel: 'Lugar, dirección o coordenadas',
  searchPlaceholder: 'Lugar, dirección o 42.50, 1.52',
  clear: 'Borrar',
  engine: 'Geocodificador',
  compare: 'Comparar',
  hintPhoton: 'Los resultados salen mientras escribes. También puedes tocar el mapa para ver qué hay.',
  hintNominatim: 'Nominatim no completa palabras: escribe la búsqueda y pulsa Buscar.',
  hintCompare: 'Photon responde mientras escribes. Pulsa Buscar para preguntar a los dos y comparar.',
  noResults: 'Sin resultados.',
  searching: 'Buscando…',
  slow: 'Seguimos esperando. Las primeras consultas tras un reinicio pueden ser lentas.',
  resultsIn: '{count} en {ms} ms',

  coordinates: 'Coordenadas',
  askingWhat: 'Consultando este punto…',
  nothingHere: '{engine} no conoce nada alrededor de este punto.',
  away: 'a {distance} del punto',
  fromHere: 'Desde aquí',
  toHere: 'Hasta aquí',
  addStop: 'Añadir parada',
  asStop: '+ Parada',
  copy: 'Copiar',
  copied: 'Copiado',
  copyFailed: 'El navegador no ha permitido copiar',
  osmObject: 'Verlo en openstreetmap.org',

  start: 'Salida',
  end: 'Llegada',
  stop: 'Parada {letter}',
  choose: 'Elegir…',
  choosing: 'Eligiendo {stop}: busca, o toca el mapa.',
  useLocation: 'Usar mi ubicación',
  myLocation: 'Mi ubicación',
  locating: 'Localizando…',
  moveUp: 'Subir {stop}',
  moveDown: 'Bajar {stop}',
  remove: 'Quitar {stop}',
  reverseStops: 'Invertir',
  clearStops: 'Vaciar',
  profile: 'Perfil',
  preference: 'Preferencia',
  recommended: 'Recomendada',
  fastest: 'Más rápida',
  shortest: 'Más corta',
  limits: 'Este servidor permite hasta {limits}.',
  limitDistance: '{distance} por ruta',
  limitPoints: '{count} puntos',
  and: ' y ',
  calculate: 'Calcular',
  calculating: 'Calculando…',
  routeHint: 'Elige una salida y una llegada: toca aquí una fila, o toca el mapa.',
  noRoute: 'La respuesta no trae ninguna ruta.',
  distance: 'Distancia',
  time: 'Tiempo',
  instructions: 'Indicaciones',
  leg: 'De {from} a {to}',
  pointProblem: 'Revisa {stop}.',

  reachHint: 'La zona a la que se puede llegar desde un punto.',
  from: 'Desde',
  measure: 'Medida',
  minutes: 'Minutos',
  kilometres: 'Kilómetros',
  rings: 'Anillos',
  ringsHint: 'Más de un anillo necesita maximum_intervals en ors-config.yml.',
  needPoint: 'Elige antes un punto.',
  matrixHint: 'Distancia y tiempo entre todos los puntos. Hacen falta al menos dos.',
  matrixCorner: 'Desde, hasta',
  noWay: 'sin paso',

  requestsHint: 'Aquí sale lo que esta aplicación pide a los servicios. Aún no hay nada.',
  newRequest: 'Nueva petición',
  example: 'Ejemplo',
  method: 'Método',
  address: 'Dirección',
  body: 'Cuerpo',
  send: 'Enviar',
  sending: 'Enviando…',
  response: 'Respuesta',
  copyCurl: 'Copiar como curl',
  copyResponse: 'Copiar respuesta',
  empty: '(vacía)',
  cut: 'Solo se muestra el principio. «Copiar respuesta» la copia entera.',
  badAddress: 'La dirección tiene que ser de este sitio y empezar por {prefixes}.',
  badBody: 'El cuerpo no es JSON válido. Puedes enviarlo igualmente.',
  noAnswer: 'Sin respuesta',

  services: 'Servicios',
  checkAgain: 'Comprobar otra vez',
  checking: 'Comprobando…',
  up: 'Funciona',
  starting: 'Arrancando, aún no está listo',
  down: 'No disponible',
  mapDate: 'mapa del {date}',
  version: 'versión {version}',
  downHint: 'Puede estar parado, o no formar parte de esta instalación. Los demás no lo necesitan.',
  configProblems: 'config.json tiene valores que no son válidos y no se han usado: {names}.',
  privacy: 'Privacidad',
  privacyLocal: 'Este navegador guarda la última vista del mapa, el geocodificador y el perfil. Nada más.',
  privacyTiles:
    'El mapa de fondo viene de {host}, que ve tu dirección IP, la dirección de este sitio y la zona que miras. Tus búsquedas y rutas solo van a este sitio.',
  privacyNoTiles: 'No hay mapa de fondo, así que nada va a otros sitios.',
  licences: 'Licencias',
  source: 'Código fuente',
  about: 'Acerca de',
  mapData: 'Datos del mapa',

  tilesFailed: 'El mapa de fondo no carga. Todo lo demás funciona.',
  locationInsecure: 'La ubicación necesita HTTPS (o localhost), y esta página se ha abierto sin él.',
  locationDenied: 'El navegador ha denegado la ubicación. Permítela para este sitio en sus ajustes.',
  locationFailed: 'El dispositivo no ha podido localizarse. Prueba al aire libre, o toca el mapa.',

  offline: 'Sin conexión. Revisa la red y prueba otra vez.',
  network: 'El servidor no responde. Revisa la conexión y que estés en la red o la VPN correcta.',
  timeout: '{service} ha tardado demasiado. Prueba otra vez: las primeras consultas son las más lentas.',
  forbidden: 'El servidor no te deja entrar ({status}). Comprueba que estás en una red permitida.',
  missing: 'El servidor web no publica esta dirección (404). Revisa su configuración y config.json.',
  busy: 'Demasiadas peticiones en poco tiempo. Espera unos segundos y prueba otra vez.',
  downError: '{service} no está disponible ({status}). Puede estar parado, o no instalado aquí.',
  startingError: '{service} está arrancando. Prueba otra vez en un momento.',
  refused: '{service} ha rechazado la petición.',
  broken: '{service} ha fallado ({status}).',
  unexpected: 'La respuesta no viene de {service}. Revisa las direcciones de config.json.',
  ors2004: 'La ruta supera los límites de este servidor.',
  ors2009: 'No hay forma de unir estos puntos con este perfil.',
  ors2010: 'Uno de los puntos no tiene cerca ninguna vía para este perfil.',
  ors3004: 'El alcance supera el límite de este servidor.',
  ors3012: 'Este servidor no permite tantos anillos.',
  ors6004: 'Son demasiados puntos para este servidor.',
  orsOutside: 'Uno de los puntos está fuera del mapa de este servidor.',
}

export function pickLocale(languages: readonly string[]): 'en' | 'es' {
  for (const language of languages) {
    if (/^es\b/i.test(language)) return 'es'
    if (/^en\b/i.test(language)) return 'en'
  }
  return 'en'
}

export const locale = pickLocale(typeof navigator === 'undefined' ? [] : (navigator.languages ?? []))
const messages = locale === 'es' ? es : en

export function t(key: Key, values: Record<string, string | number> = {}): string {
  return messages[key].replace(/\{(\w+)\}/g, (whole, name: string) => String(values[name] ?? whole))
}

const PROFILES: Record<string, [english: string, spanish: string]> = {
  'driving-car': ['Car', 'Coche'],
  'driving-hgv': ['Truck', 'Camión'],
  'cycling-regular': ['Bike', 'Bicicleta'],
  'cycling-road': ['Road bike', 'Bicicleta de carretera'],
  'cycling-mountain': ['Mountain bike', 'Bicicleta de montaña'],
  'cycling-electric': ['Electric bike', 'Bicicleta eléctrica'],
  'foot-walking': ['Walking', 'A pie'],
  'foot-hiking': ['Hiking', 'Senderismo'],
  wheelchair: ['Wheelchair', 'Silla de ruedas'],
  'public-transport': ['Public transport', 'Transporte público'],
}

/** Custom profiles have only their own name. */
export function profileLabel(name: string): string {
  const label = Object.hasOwn(PROFILES, name) ? PROFILES[name]![locale === 'es' ? 1 : 0] : null
  return label ? `${label} (${name})` : name
}

const ORS_CODES: Partial<Record<number, Key>> = {
  2004: 'ors2004',
  2009: 'ors2009',
  2010: 'ors2010',
  3004: 'ors3004',
  3012: 'ors3012',
  6004: 'ors6004',
  6010: 'orsOutside',
}

/** What happened, in words of this app. The service's own go in `detail`. */
export function describe(failure: Failure, service: string): string {
  const { kind, code } = failure
  const values = { service, status: failure.status ?? '-' }
  if (kind === 'down') return t('downError', values)
  if (kind === 'starting') return t('startingError', values)
  const known = code === null ? undefined : ORS_CODES[code]
  return t(kind === 'refused' && known ? known : kind, values)
}

export function formatDistance(metres: number): string {
  const [value, unit, digits] =
    metres < 1000 ? [Math.round(metres), 'meter', 0] as const : [metres / 1000, 'kilometer', metres < 100_000 ? 1 : 0] as const
  return new Intl.NumberFormat(locale, { style: 'unit', unit, maximumFractionDigits: digits }).format(value)
}

export function formatDuration(seconds: number): string {
  const minutes = Math.round(seconds / 60)
  if (minutes < 60) return `${seconds > 0 ? Math.max(1, minutes) : 0} min`
  return `${Math.floor(minutes / 60)} h ${String(minutes % 60).padStart(2, '0')} min`
}

/** For areas: 20 minutes in 3 rings are 6.7, and rounding would hide it. */
export const formatMinutes = (seconds: number): string =>
  `${new Intl.NumberFormat(locale, { maximumFractionDigits: 1 }).format(seconds / 60)} min`

export function formatDate(text: string): string {
  const date = new Date(text)
  return Number.isNaN(date.getTime()) ? '' : new Intl.DateTimeFormat(locale, { dateStyle: 'medium', timeZone: 'UTC' }).format(date)
}
