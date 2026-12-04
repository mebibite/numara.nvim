// Currencies and exchange rates: a port of Numara's src/js/calc/currencies.js, minus the DOM.
// Numara keeps them in its electron store; here they are cached in <cacheDir>/currencies.json.
import fs from 'node:fs'
import path from 'node:path'
import { DEFAULTS } from '../vendor/numara-core/currencyDefaults.js'
import { hasBuiltinConflict } from '../vendor/numara-core/mathInstance.js'

const RATES_URL = 'https://api.frankfurter.dev/v2/rates?base=USD'
const SYMBOLS_URL = 'https://api.frankfurter.dev/v2/currencies'

// Codes, symbols and names come from the network (and the cache): accept only what a currency
// looks like (ISO codes plus the API's crypto codes such as USDT), and keep them in maps
// without a prototype, so a code like "__proto__" can't reach Object.prototype.
const isCode = (code) => typeof code === 'string' && /^[A-Z][A-Z0-9]{1,9}$/.test(code)
const cleanSymbol = (symbol) => (typeof symbol === 'string' && symbol.length <= 8 ? symbol : null)
const cleanName = (name, code) => (typeof name === 'string' && name.length > 0 && name.length <= 100 ? name : code)
const cleanRate = (rate) => (typeof rate === 'number' && Number.isFinite(rate) && rate > 0 ? rate : undefined)
const cleanDate = (date) => (typeof date === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(date) ? date : null)

/** A currency map from untrusted data (the cache file): valid entries only, no prototype. */
function cleanCurrencies(list) {
  const out = Object.create(null)
  if (!list || typeof list !== 'object') return out
  for (const [code, info] of Object.entries(list)) {
    if (!isCode(code) || !info || typeof info !== 'object') continue
    out[code] = { symbol: cleanSymbol(info.symbol) || code, name: cleanName(info.name, code) }
    const rate = cleanRate(info.rate)
    if (rate) out[code].rate = rate
  }
  return out
}

const isSymbolConflict = (symbol) => !symbol || /\s/.test(symbol) || hasBuiltinConflict(symbol)
const isMathUnit = (code, symbol) => hasBuiltinConflict(code) || Boolean(symbol && isSymbolConflict(symbol))

async function fetchJSON(url, retries = 3) {
  for (let attempt = 0; attempt < retries; attempt++) {
    try {
      const response = await fetch(url, { signal: AbortSignal.timeout(10000) })
      if (!response.ok) {
        const httpError = new Error(`HTTP error ${response.status}`)
        httpError.status = response.status
        throw httpError
      }
      const contentType = response.headers.get('content-type') || ''
      if (!contentType.includes('application/json')) {
        throw new Error(`Unexpected currency API response format (${contentType || 'unknown'})`)
      }
      return await response.json()
    } catch (error) {
      if (attempt === retries - 1 || (error.status >= 400 && error.status < 500)) throw error
      await new Promise((resolve) => setTimeout(resolve, 1000 * 2 ** attempt))
    }
  }
}

function buildCurrencies(symbolList, rateList, previous) {
  const currencies = Object.create(null)
  for (const [code, def] of Object.entries(DEFAULTS)) currencies[code] = { ...def }

  if (Array.isArray(symbolList)) {
    for (const entry of symbolList) {
      const code = entry?.iso_code
      const symbol = cleanSymbol(entry?.symbol)
      const name = cleanName(entry?.name, code)
      if (!isCode(code) || isMathUnit(code)) continue
      if (currencies[code]) {
        if (currencies[code].symbol === code && symbol && !isSymbolConflict(symbol)) currencies[code].symbol = symbol
        continue
      }
      currencies[code] = { symbol: symbol && !isSymbolConflict(symbol) ? symbol : code, name: name || code }
    }
  } else if (previous) {
    for (const [code, info] of Object.entries(previous)) {
      if (isCode(code) && !currencies[code] && info && !isMathUnit(code, info.symbol)) {
        currencies[code] = { symbol: info.symbol || code, name: info.name || code }
      }
    }
  }

  let lastDate = null
  if (Array.isArray(rateList)) {
    for (const entry of rateList) {
      const code = entry?.quote
      const numRate = Number(entry?.rate)
      const date = cleanDate(entry?.date)
      if (!isCode(code) || !Number.isFinite(numRate) || numRate <= 0) continue
      if (!currencies[code] && isMathUnit(code, null)) continue
      currencies[code] = currencies[code] || { symbol: code, name: code }
      currencies[code].rate = 1 / numRate
      if (date) lastDate = date
    }
  }
  return { currencies, lastDate }
}

export class Currencies {
  /** @param {{cacheDir?: string, offline?: boolean, onUpdate: (date: string|null) => void}} opts */
  constructor({ cacheDir, offline = false, onUpdate }) {
    this.file = cacheDir ? path.join(cacheDir, 'currencies.json') : null
    this.offline = offline
    this.onUpdate = onUpdate
    this.interval = null
    this.inFlight = null

    // initCurrencies(): stored list with Numara's defaults on top, minus anything shadowing math.js.
    const cached = this.read()
    const stored = cleanCurrencies(cached?.currencies)
    if (!Object.keys(stored).length) stored.USD = { ...DEFAULTS.USD }
    for (const [code, def] of Object.entries(DEFAULTS)) stored[code] = { ...(stored[code] || {}), ...def }
    for (const code of Object.keys(stored)) {
      if (!DEFAULTS[code] && isMathUnit(code, stored[code].symbol)) delete stored[code]
    }
    this.currencies = stored
    this.rateDate = cleanDate(cached?.rateDate)
  }

  read() {
    try {
      return this.file && JSON.parse(fs.readFileSync(this.file, 'utf8'))
    } catch {
      return null
    }
  }

  write() {
    if (!this.file) return
    try {
      fs.mkdirSync(path.dirname(this.file), { recursive: true })
      fs.writeFileSync(this.file, JSON.stringify({ currencies: this.currencies, rateDate: this.rateDate }))
    } catch {
      // The cache is best effort.
    }
  }

  /** What Numara does on start and when settings change: fetch unless manual, then every interval. */
  schedule(settings) {
    clearInterval(this.interval)
    this.interval = null
    if (this.offline || !settings.currency) return
    if (settings.currencyInterval !== 'manual' || !this.rateDate) this.update()
    const interval = +settings.currencyInterval
    if (interval > 0) {
      this.interval = setInterval(() => this.update(), interval)
      this.interval.unref()
    }
  }

  /** getRates(): fetch symbols and rates now. Resolves to an error message, or null. */
  update() {
    if (this.offline) return Promise.resolve('offline')
    this.inFlight ??= (async () => {
      try {
        const [symbols, rates] = await Promise.all([fetchJSON(SYMBOLS_URL).catch(() => null), fetchJSON(RATES_URL)])
        const { currencies, lastDate } = buildCurrencies(symbols, rates, this.currencies)
        this.currencies = currencies
        if (lastDate) this.rateDate = lastDate
        this.write()
        this.onUpdate(this.rateDate)
        return null
      } catch (error) {
        return String(error)
      } finally {
        this.inFlight = null
      }
    })()
    return this.inFlight
  }

  stop() {
    clearInterval(this.interval)
  }
}
