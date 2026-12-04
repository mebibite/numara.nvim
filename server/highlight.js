// Syntax highlighting: a port of Numara's CodeMirror mode (src/js/editor/mode.js). Tokens come
// out with Numara's style names (comment, number, operator, variable, lineNo, unit, …), computed
// against the page's last calculation exactly as Numara does it.
import {
  constantTokens,
  currencyCodeTokens,
  currencySymbolRegex,
  currencyTokens,
  dateTimeMethodsSet,
  functionTokens,
  keywordTokens,
  unitTokens
} from './tables.js'

/** The parts of CodeMirror's StringStream the mode uses. */
class StringStream {
  constructor(string) {
    this.string = string
    this.pos = 0
    this.start = 0
  }

  sol() {
    return this.pos === 0
  }

  eol() {
    return this.pos >= this.string.length
  }

  next() {
    if (this.pos < this.string.length) return this.string.charAt(this.pos++)
  }

  eatSpace() {
    const start = this.pos
    while (/[\s\u00a0]/.test(this.string.charAt(this.pos))) ++this.pos
    return this.pos > start
  }

  eatWhile(re) {
    const start = this.pos
    while (this.pos < this.string.length && re.test(this.string.charAt(this.pos))) ++this.pos
    return this.pos > start
  }

  match(pattern) {
    const match = this.string.slice(this.pos).match(pattern)
    if (match && match.index > 0) return null
    if (match) this.pos += match[0].length
    return match
  }

  current() {
    return this.string.slice(this.start, this.pos)
  }
}

/** The 'numara' mode's token(). `app` is { mathScope: Map, scopeTypes, scopeProperties, udfList, uduList }. */
function token(stream, state, app) {
  if (stream.sol()) state.lastToken = null

  if (stream.eatSpace()) return null

  if (stream.match(/^"(?:\\.|[^"\\])*"?/)) {
    state.lastToken = 'text'
    return 'text'
  }

  if (stream.match(/\/\/.*/) || stream.match(/#.*/)) {
    state.lastToken = 'comment'
    return 'comment'
  }

  if (stream.match(/^(?:0x[\da-f]+|0b[01]+|0o[0-7]+|(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)/i)) {
    state.lastToken = 'number'
    return 'number'
  }

  if (stream.match(/(?:\+|-|\*|\/|,|;|\.|:|@|~|=|>|<|&|\||`|'|\^|\?|!|%)/)) {
    const isDot = stream.current() === '.'
    let nextState = 'operator'
    if (isDot) {
      if (state.lastToken === 'formulajs') nextState = 'formulajs.'
      else if (state.lastToken === 'nerdamer') nextState = 'nerdamer.'
      else if (state.lastToken === 'datetime') nextState = 'datetime.'
    }
    state.lastToken = nextState
    return 'operator'
  }

  if (stream.match(/\bformulajs(?=[.]|\b)/)) {
    state.lastToken = 'formulajs'
    return 'formulajs'
  }

  if (stream.match(/\bnerdamer(?=[.(]|\b)/)) {
    state.lastToken = 'nerdamer'
    return 'nerdamer'
  }

  if (stream.match(/\bDateTime(?=[.]|\b)/)) {
    state.lastToken = 'datetime'
    return 'datetime'
  }

  const prevChar = stream.pos > 0 ? stream.string.charAt(stream.pos - 1) : ''

  if (currencySymbolRegex && (!prevChar || !/[\w\p{L}\p{M}]/u.test(prevChar)) && stream.match(currencySymbolRegex)) {
    state.lastToken = 'currency'
    return 'currency'
  }

  stream.eatWhile(/[\w\p{L}\p{M}]/u)

  const cmStream = stream.current()

  let style = null
  if (cmStream) {
    if (state.lastToken === 'formulajs.') {
      style = 'excel'
    } else if (state.lastToken === 'nerdamer.') {
      style = 'nerdamer'
    } else if (state.lastToken === 'datetime.') {
      style = 'function'
    } else {
      const memberMatch = stream.string.slice(0, stream.start).match(/([\p{L}\p{M}_$][\p{L}\p{M}\w$]*)\.\s*$/u)
      const parentIdent = memberMatch?.[1]
      const memberKey = parentIdent ? `${parentIdent}.${cmStream}` : null
      const isMemberVariable =
        parentIdent &&
        ((app.mathScope.has(memberKey) && app.scopeTypes?.[memberKey] !== 'function') ||
          app.scopeProperties?.[parentIdent]?.includes?.(cmStream))

      if (isMemberVariable) style = 'variable'
      else if (parentIdent && dateTimeMethodsSet.has(cmStream)) style = 'function'
      else if (currencyTokens.has(cmStream)) style = 'currency'
      else if (/\bline\d+\b/.test(cmStream)) style = 'lineNo'
      else if (keywordTokens.has(cmStream)) style = 'keyword'
      else if (app.mathScope.has(cmStream) && app.scopeTypes?.[cmStream] !== 'function') style = 'variable'
      else if (currencyCodeTokens.has(cmStream)) style = 'currency'
      else if (functionTokens.has(cmStream)) style = 'function'
      else if (constantTokens.has(cmStream)) style = 'constant'
      else if (unitTokens.has(cmStream)) style = 'unit'
      else if (app.udfList.includes(cmStream)) style = 'udf'
      else if (app.uduList.includes(cmStream)) style = 'udu'
      else style = 'text'
    }
  }

  if (style) {
    state.lastToken = style
    return style
  }

  stream.next()
  state.lastToken = 'text'
  return 'text'
}

/**
 * Tokens for every line, like CodeMirror running the mode: [[start, end, style], …] per line,
 * in UTF-16 columns, adjacent tokens of one style merged. Whitespace (style null) is left out.
 * @param {string[]} lines
 * @param {{scope?: object, scopeTypes?: object, scopeProperties?: object, udfList?: string[], uduList?: string[]}} calc
 */
export function highlight(lines, calc = {}) {
  const app = {
    mathScope: new Set(Object.keys(calc.scope || {})),
    scopeTypes: calc.scopeTypes || {},
    scopeProperties: calc.scopeProperties || {},
    udfList: calc.udfList || [],
    uduList: calc.uduList || []
  }
  return lines.map((line) => {
    const out = []
    if (!line) return out // blankLine
    const stream = new StringStream(line)
    const state = { lastToken: null }
    while (!stream.eol()) {
      stream.start = stream.pos
      const style = token(stream, state, app)
      if (stream.pos === stream.start) stream.next() // CodeMirror's guard against a stuck mode
      if (!style) continue
      const last = out[out.length - 1]
      if (last && last[1] === stream.start && last[2] === style) last[1] = stream.pos
      else out.push([stream.start, stream.pos, style])
    }
    return out
  })
}
