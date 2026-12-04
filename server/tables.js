// Token tables from Numara's src/js/editor/constants.js, shared by autocomplete (hints.js)
// and highlighting (highlight.js).
import { DateTime } from 'luxon'
import { keywords } from '../vendor/numara-core/hintKeywords.js'
import { hasBuiltinConflict, math } from '../vendor/numara-core/mathInstance.js'
import { escapeRegExp } from '../vendor/numara-core/utils.js'

export { keywords }

const mathEntries = Object.entries(math.expression.mathWithTransform)

export const mathFunctions = mathEntries.filter(([k]) => typeof math[k] === 'function')
export const mathConstants = mathEntries.filter(
  ([k]) =>
    typeof math[k] !== 'function' &&
    typeof math[k] !== 'boolean' &&
    (math[k]?.value || math[k]?.isComplex || ((math[k] === null || typeof math[k] === 'number') && !isNaN(math[k])))
)

export const allUnits = Object.values(math.Unit.UNITS).flatMap((unit) =>
  Object.values(unit.prefixes).map((prefix) => {
    const token = prefix.name + unit.name
    const unitBase = unit.base.key.replaceAll('_', ' ').toLowerCase()
    const unitCat = unitBase.charAt(0).toUpperCase() + unitBase.slice(1)
    return { token, hint: { text: token, desc: unitCat + ' unit', kind: 'unit' } }
  })
)

export const functionTokens = new Set(mathFunctions.map(([f]) => f))
export const constantTokens = new Set(mathConstants.map(([c]) => c))
export const unitTokens = new Set(allUnits.map((u) => u.token))
export const keywordTokens = new Set(keywords.map((key) => key.text))
export const currencyTokens = new Map()
export const currencyCodeTokens = new Set()
export let currencySymbolRegex = null

const INTERNAL_LUXON_STATICS = new Set([
  'parseFormatForOpts',
  'expandFormat',
  'resetCache',
  'buildFormatParser',
  'fromFormatParser',
  'fromFormatExplain',
  'fromStringExplain'
])

export const dateTimeStaticMethods = Object.getOwnPropertyNames(DateTime).filter(
  (prop) => typeof DateTime[prop] === 'function' && !INTERNAL_LUXON_STATICS.has(prop)
)
export const dateTimeInstanceMethods = Object.getOwnPropertyNames(DateTime.prototype).filter(
  (prop) => typeof DateTime.prototype[prop] === 'function' && prop !== 'constructor' && !prop.startsWith('_')
)
export const dateTimeMethodsSet = new Set([...dateTimeStaticMethods, ...dateTimeInstanceMethods])

/** refreshCurrencyTokens(): symbol glyphs and ISO codes from the currencies map. */
export function refreshCurrencyTokens(currencies) {
  currencyTokens.clear()
  currencyCodeTokens.clear()
  const nonAsciiWordSymbols = []

  for (const [code, c] of Object.entries(currencies || {})) {
    currencyCodeTokens.add(code)
    const lowerCode = code.toLowerCase()
    if (!hasBuiltinConflict(lowerCode)) currencyCodeTokens.add(lowerCode)
    if (c?.symbol && !currencyTokens.has(c.symbol)) {
      currencyTokens.set(c.symbol, code)
      if (!/^[a-zA-Z]+$/.test(c.symbol)) nonAsciiWordSymbols.push(c.symbol)
    }
  }

  const patterns = nonAsciiWordSymbols
    .sort((a, b) => b.length - a.length)
    .map((sym) => {
      const endsWithLetter = /[\p{L}\p{M}]$/u.test(sym)
      return `${escapeRegExp(sym)}${endsWithLetter ? '(?![\\p{L}\\p{M}_])' : ''}`
    })
  currencySymbolRegex = patterns.length ? new RegExp(`^(?:${patterns.join('|')})`, 'u') : null
}
