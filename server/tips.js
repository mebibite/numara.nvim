// Keyword tips: a port of Numara's src/js/editor/tooltips.js. Numara shows these on hover; here
// they are asked for at the cursor (K). The token under the cursor and the one before it come
// from the same mode as highlighting, so the tip matches the colour.
import { isCommaDecimal } from '../vendor/numara-core/utils.js'
import { highlight } from './highlight.js'
import { allUnits, currencyTokens, dateTimeInstanceMethods, keywords } from './tables.js'
import { math } from '../vendor/numara-core/mathInstance.js'

const keywordMap = new Map(keywords.map((k) => [k.text, k]))
const unitDesc = new Map(allUnits.map((u) => [u.token, u.hint.desc]))
const dateTimeInstanceMethodsSet = new Set(dateTimeInstanceMethods)

/** getPrecededByName(): the token text before a '.' token, if the previous token is a dot. */
function precededByName(tokens, i, line) {
  const parts = []
  for (let j = i - 1; j >= 0 && parts.length < 2; j--) {
    const text = line.slice(tokens[j][0], tokens[j][1]).trim()
    if (text) parts.push(text)
  }
  return parts[0] === '.' ? parts[1] || null : null
}

function functionTip(text, parentName, settings) {
  if (parentName === 'formulajs') return { text: 'Excel function' }
  if (parentName === 'nerdamer') return { text: 'Nerdamer' }
  if (parentName === 'DateTime') return { text: 'Luxon DateTime method', code: [`DateTime.${text}(...)`] }
  if (parentName && dateTimeInstanceMethodsSet.has(text)) return { text: 'Luxon DateTime method', code: [`.${text}(...)`] }
  if (text === 'page') return { text: 'Import variables from another page', code: ['page("pageName")'] }
  try {
    const tip = math.help(text).toJSON()
    const syntax = tip.syntax.map((s) => s.replaceAll(/,/g, isCommaDecimal(settings) ? ';' : ','))
    return { text: tip.description, code: syntax }
  } catch {
    return { text: 'Description not available' }
  }
}

/**
 * The tip for the token at column `ch` (UTF-16) of `line`, or null where Numara shows none.
 * @param {{line: string, ch: number, calc: object, currencies: object, settings: object}} req
 * @returns {{text: string, code?: string[], from: number, to: number} | null}
 */
export function tip({ line, ch, calc = {}, currencies = {}, settings = {} }) {
  const tokens = highlight([line], calc)[0]
  const i = tokens.findIndex(([from, to]) => from <= ch && ch < to)
  if (i < 0) return null
  const [from, to, style] = tokens[i]
  const text = line.slice(from, to)
  const scope = calc.scope || {}
  const parentName = precededByName(tokens, i, line)

  let out = null
  switch (style) {
    case 'function':
      out = functionTip(text, parentName, settings)
      break
    case 'udf':
      out = { text: 'User defined function' }
      break
    case 'udu':
      out = { text: 'User defined unit' }
      break
    case 'currency': {
      const code = currencyTokens.get(text) || text?.toUpperCase()
      out = { text: currencies[code]?.name || 'Description not available' }
      break
    }
    case 'unit':
      out = { text: unitDesc.get(text) || 'Unit description not available' }
      break
    case 'constant':
      try {
        out = { text: math.help(text).doc.description }
      } catch {
        out = null
      }
      break
    case 'variable': {
      const key = parentName ? `${parentName}.${text}` : text
      const val = scope[key]
      if (val !== undefined && val !== '' && calc.scopeTypes?.[key] !== 'function') out = { text: String(val) }
      break
    }
    case 'lineNo':
      out = { text: calc.scopeTypes?.[text] === 'function' ? 'Function' : String(scope[text] ?? 'Undefined') }
      break
    case 'keyword':
      out = { text: keywordMap.get(text)?.desc || 'Keyword description not available' }
      break
    case 'formulajs':
      out = { text: 'Formulajs' }
      break
    case 'nerdamer':
      out = { text: 'Nerdamer' }
      break
    case 'excel':
      out = { text: 'Excel function' }
      break
    case 'datetime':
      out = { text: 'Luxon DateTime' }
      break
  }
  return out && { ...out, from, to }
}
