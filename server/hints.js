// Autocomplete: a port of Numara's src/js/editor/hints.js and the hint tables in
// src/js/editor/constants.js, without CodeMirror. Same candidates, same matching (case-insensitive
// prefix, numeric sort), same special cases: page("…") names, DateTime./formulajs. members, object
// and page properties after a dot, DateTime instance methods, and lineN only for earlier lines.
import { isInternalScopeKey } from '../vendor/numara-core/constants.js'
import { math } from '../vendor/numara-core/mathInstance.js'
import { stripComments, stripLeadingColonLabel } from '../vendor/numara-core/preprocessor.js'
import { escapeRegExp, findPageByRef } from '../vendor/numara-core/utils.js'
import { allUnits, dateTimeInstanceMethods, dateTimeStaticMethods, keywords, keywordTokens, mathConstants, mathFunctions } from './tables.js'

// --- hint lists (editor/hints.js) --------------------------------------------------

const constantDesc = (c) => {
  try {
    return math.help(c).doc.description
  } catch {
    return undefined
  }
}

const functionHints = mathFunctions.filter(([f]) => f !== 'DateTime').map(([f]) => ({ text: f, kind: 'function' }))
const constantHints = mathConstants.map(([c]) => ({ text: c, desc: constantDesc(c), kind: 'constant' }))
const keywordHints = keywords.map((key) => ({ ...key, kind: 'keyword' }))
const dateTimeStaticHints = [
  { text: 'DateTime', kind: 'datetime', desc: 'Luxon DateTime class' },
  ...dateTimeStaticMethods.map((m) => ({ text: `DateTime.${m}`, kind: 'datetime', desc: `DateTime.${m} static method` }))
]
let excelHints = []
const currencyHints = new Map() // code → hint; Numara adds each currency once

const unitHints = allUnits.map((u) => u.hint)
const numaraHints = () => [
  ...functionHints,
  ...constantHints,
  ...unitHints,
  ...keywordHints,
  ...excelHints,
  ...dateTimeStaticHints,
  ...currencyHints.values()
]

/** registerExcelFunctions() */
export function registerExcelFunctions(keys) {
  if (!Array.isArray(keys) || excelHints.length > 0) return
  excelHints = keys.map((key) => ({ text: `formulajs.${key}`, kind: 'excel' }))
}

/** The currency part of applyCurrenciesState(). */
export function registerCurrencies(currencies) {
  for (const [code, { name }] of Object.entries(currencies)) {
    if (!currencyHints.has(code)) {
      currencyHints.set(code, { text: code, desc: name, kind: 'currency' })
    }
  }
}

function getPageExportedVars(rawPageName, pages) {
  const foundPage = findPageByRef(pages, rawPageName)
  if (!foundPage || !foundPage.data) return null
  const varNames = new Set()
  for (const rawLine of foundPage.data.split('\n')) {
    const cleaned = stripLeadingColonLabel(stripComments(rawLine.trim())).trim()
    const varName = cleaned.match(/^([\p{L}\p{M}_$][\p{L}\p{M}\w$]*)\s*=[^=]/u)?.[1]
    if (varName && !isInternalScopeKey(varName)) varNames.add(varName)
  }
  return varNames.size > 0 ? [...varNames] : null
}

const byText = (a, b) => a.text.localeCompare(b.text, undefined, { numeric: true })

/**
 * The numaraHints helper.
 * @param {object} req
 * @param {string} req.line    the cursor line
 * @param {number} req.ch      cursor column in UTF-16 code units, as CodeMirror counts
 * @param {number} req.row     0-based cursor line
 * @param {string} req.doc     the page's text (for `x = page("…")` lookups)
 * @param {object} req.calc    last calculation: { scope, scopeProperties, scopeTypes, udfList, uduList }
 * @param {{id, name, data}[]} req.pages  the other pages
 * @param {string} req.activePage
 * @param {number} [req.limit]  most items to return
 * @returns {{list: {text, kind, desc?}[], from: number, to: number}} from/to in UTF-16 code units
 */
export function hints({ line, ch, row, doc = '', calc = {}, pages = [], activePage, limit = Infinity }) {
  const beforeCursor = line.slice(0, ch)

  // Suggest page names when typing inside `page("...`
  const pageArgMatch = beforeCursor.match(/\bpage\s*\(\s*(["'`])([^"'`]*)$/)
  if (pageArgMatch) {
    const partialName = pageArgMatch[2]
    const searchLower = partialName.toLowerCase()
    const list = pages
      .filter((p) => p && p.id !== activePage && p.name && p.name.toLowerCase().startsWith(searchLower))
      .map((p) => ({ text: p.name, kind: 'page', desc: 'Page' }))
      .sort(byText)
    return { list, from: ch - partialName.length, to: ch }
  }

  let start = ch
  let end = start
  while (end < line.length && /[\w.$\p{L}\p{M}]/u.test(line.charAt(end))) ++end
  while (start && /[\w.$\p{L}\p{M}]/u.test(line.charAt(start - 1))) --start

  const curStr = line.slice(start, end)
  if (!curStr) return { list: [], from: start, to: end }

  const searchWord = curStr.toLowerCase()
  const variableHints = []
  for (const key of Object.keys(calc.scope || {})) {
    if (key.includes('.') || keywordTokens.has(key)) continue
    const lineMatch = key.match(/^line(\d+)$/)
    if (lineMatch && parseInt(lineMatch[1], 10) >= row + 1) continue
    variableHints.push({ text: key, kind: lineMatch ? 'line' : 'variable' })
  }
  const userFunctionHints = (calc.udfList || []).map((name) => ({ text: name, kind: 'udf' }))
  const userUnitHints = (calc.uduList || []).map((name) => ({ text: name, kind: 'udu' }))

  let matches
  if (curStr.includes('.')) {
    const dotIndex = curStr.lastIndexOf('.')
    const prefix = curStr.slice(0, dotIndex + 1)
    const suffix = curStr.slice(dotIndex + 1).toLowerCase()
    const baseVar = prefix.slice(0, -1)
    const baseVarLower = baseVar.toLowerCase()

    if (baseVarLower === 'datetime') {
      matches = dateTimeStaticHints.filter(({ text }) => text.toLowerCase().startsWith(searchWord))
    } else if (baseVarLower === 'formulajs') {
      matches = excelHints.filter(({ text }) => text.toLowerCase().startsWith(searchWord))
    } else {
      let objectProps = baseVar ? calc.scopeProperties?.[baseVar] : null
      let displayBase = baseVar

      if (!objectProps && !baseVar) {
        const inlinePageMatch = line.slice(0, start).match(/\bpage\s*\(\s*["'`]([^"'`]+)["'`]\s*\)\s*$/)
        if (inlinePageMatch) {
          objectProps = getPageExportedVars(inlinePageMatch[1], pages)
          displayBase = `page("${inlinePageMatch[1]}")`
        }
      }

      if (!objectProps && baseVar) {
        const pageAssignRegex = new RegExp(
          `^\\s*${escapeRegExp(baseVar)}\\s*=\\s*page\\s*\\(\\s*["'\`]([^"'\`]+)["'\`]\\s*\\)`,
          'm'
        )
        const pageMatch = doc.match(pageAssignRegex)
        if (pageMatch) objectProps = getPageExportedVars(pageMatch[1], pages)
      }

      if (objectProps) {
        matches = objectProps
          .filter((prop) => prop.toLowerCase().startsWith(suffix))
          .map((prop) => ({ text: prefix + prop, kind: 'variable', desc: `${displayBase}.${prop}` }))
      } else if (calc.scopeTypes?.[baseVar] === 'datetime' || prefix.toLowerCase().startsWith('datetime.')) {
        matches = dateTimeInstanceMethods
          .filter((m) => m.toLowerCase().startsWith(suffix))
          .map((m) => ({ text: prefix + m, kind: 'datetime', desc: `DateTime.${m} instance method` }))
      } else {
        matches = []
      }
    }
  } else {
    const match = ({ text }) => text.toLowerCase().startsWith(searchWord)
    matches = [
      ...numaraHints().filter(match),
      ...variableHints.filter(match),
      ...userFunctionHints.filter(match),
      ...userUnitHints.filter(match)
    ]
  }

  // Numara lists every match; `limit` (for editors that re-ask as the word grows) keeps the
  // first ones in Numara's order and says the list was cut.
  const list = matches.sort(byText)
  if (list.length > limit) return { list: list.slice(0, limit), from: start, to: end, incomplete: true }
  return { list, from: start, to: end }
}
