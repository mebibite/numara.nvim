#!/usr/bin/env node
// Backend for numara.nvim, on Numara's own engine (vendor/numara-core). Newline-delimited JSON
// over stdin/stdout.
//
// Neovim → server: {type:'settings', settings}                       Numara settings from setup()
//                  {type:'calculate', buf, tick, name, lines, pages:[{name, lines}]}
//                  {type:'highlight', id, buf, lines}                tokens now, from the last scope
//                  {type:'complete', id, buf, name, line, ch, row, limit, pages:[{name, lines}]}
//                  {type:'tip', id, buf, line, ch}
//                  {type:'forget', buf} | {type:'wait'} | {type:'cancel'} | {type:'reload'} | {type:'rates'}
// Server → Neovim: {type:'result', buf, tick, answers:[{kind, text, copy, error}], tokens:[[[start, end, style]]]}
//                  {type:'tokens', id, tokens}   {type:'completions', id, list, from, to, incomplete}
//                  {type:'tip', id, tip:{text, code, from, to}|null}
//                  {type:'userdefs', files:[{file, problems:[{line, message}]}]}
//                  {type:'timeout', buf, line} | {type:'rates', date} | {type:'error', message}
// Columns (start, end, ch, from, to) are UTF-16 code units, as CodeMirror and LSP count.
//
// Arguments: --config <dir> (functions.json, units.json)  --cache <dir> (rates)  --offline
import readline from 'node:readline'
import { DEFAULT_SETTINGS } from '../vendor/numara-core/defaultSettings.js'
import { Calculator } from './calculator.js'
import { Currencies } from './currencies.js'
import { highlight } from './highlight.js'
import { hints, registerCurrencies, registerExcelFunctions } from './hints.js'
import { refreshCurrencyTokens } from './tables.js'
import { tip } from './tips.js'
import { loadUserDefs } from './userdefs.js'

const send = (msg) => process.stdout.write(JSON.stringify(msg) + '\n')
process.stdout.on('error', () => process.exit(0))

const arg = (name) => {
  const i = process.argv.indexOf(name)
  return i > 0 ? process.argv[i + 1] : undefined
}

let settings = { ...DEFAULT_SETTINGS }
let settingsReceived = false

const calc = new Calculator()

const currencies = new Currencies({
  cacheDir: arg('--cache'),
  offline: process.argv.includes('--offline'),
  onUpdate: (date) => {
    registerCurrencies(currencies.currencies)
    refreshCurrencyTokens(currencies.currencies)
    calc.clearCache()
    send({ type: 'rates', date })
  }
})
registerCurrencies(currencies.currencies)
refreshCurrencyTokens(currencies.currencies)

// User definitions load asynchronously (each item is checked in the worker); calculations wait.
let userDefs = { udf: '', udu: '' }
let loadingDefs = null
function reloadUserDefs() {
  loadingDefs = loadUserDefs(arg('--config'), (kind, items) => calc.validate(kind, items, currencies.currencies)).then(
    (defs) => {
      userDefs = defs
      loadingDefs = null
      send({ type: 'userdefs', files: defs.files })
      calc.clearCache()
      next()
    }
  )
}

const reported = new Set() // engine problems already shown, so each appears once
function report(messages) {
  for (const message of messages) {
    if (reported.has(message)) continue
    reported.add(message)
    send({ type: 'error', message })
  }
}

const toPages = (pages) => (pages || []).map((p) => ({ id: p.name, name: p.name, data: p.lines.join('\n') }))

// One request per buffer waits while a calculation runs, so editing two buffers at once never
// drops a result; a newer request for the same buffer replaces the waiting one.
const queue = new Map() // buf → request
let busy = null
const lastCalc = new Map() // buf → { calc, doc } for highlighting, completion and tips

function next() {
  if (loadingDefs || calc.busy || queue.size === 0) return maybeExit()
  const [buf, req] = queue.entries().next().value
  queue.delete(buf)
  busy = req
  calc.calculate({
    activePage: req.name,
    lines: req.lines,
    pages: toPages(req.pages),
    settings: { ...settings, lineErrors: true },
    currencies: currencies.currencies,
    udf: userDefs.udf,
    udu: userDefs.udu
  })
}

// Numara's 'syntax' setting: off means its plain mode, no colours.
const tokensFor = (lines, buf) => (settings.syntax ? highlight(lines, lastCalc.get(buf)?.calc) : lines.map(() => []))

calc.on('result', (msg) => {
  const req = busy
  busy = null
  registerExcelFunctions(calc.formulajsKeys)
  if (msg.error) send({ type: 'error', message: msg.error })
  else {
    report(msg.problems || [])
    const { scope, scopeProperties, scopeTypes, udfList, uduList } = msg
    lastCalc.set(req.buf, { calc: { scope, scopeProperties, scopeTypes, udfList, uduList }, doc: req.lines.join('\n') })
    send({ type: 'result', buf: req.buf, tick: req.tick, answers: msg.answers, tokens: tokensFor(req.lines, req.buf) })
  }
  next()
})
calc.on('timeout', ({ line }) => send({ type: 'timeout', buf: busy?.buf, line }))
calc.on('crash', (err) => {
  busy = null
  send({ type: 'error', message: String(err?.message || err) })
  next()
})

function complete(msg) {
  const last = lastCalc.get(msg.buf) || {}
  const result = hints({
    line: msg.line,
    ch: msg.ch,
    row: msg.row,
    doc: last.doc,
    calc: last.calc,
    pages: toPages(msg.pages),
    activePage: msg.name,
    limit: msg.limit ?? Infinity
  })
  send({ type: 'completions', id: msg.id, ...result })
}

const rl = readline.createInterface({ input: process.stdin })
rl.on('line', (line) => {
  let msg
  try {
    msg = JSON.parse(line)
  } catch {
    return send({ type: 'error', message: 'invalid JSON from editor' })
  }
  if (msg.type === 'calculate') {
    queue.set(msg.buf, msg)
    next()
  } else if (msg.type === 'highlight') {
    send({ type: 'tokens', id: msg.id, tokens: tokensFor(msg.lines, msg.buf) })
  } else if (msg.type === 'complete') {
    complete(msg)
  } else if (msg.type === 'tip') {
    const result = tip({ line: msg.line, ch: msg.ch, calc: lastCalc.get(msg.buf)?.calc, currencies: currencies.currencies, settings })
    send({ type: 'tip', id: msg.id, tip: result })
  } else if (msg.type === 'settings') {
    const prev = settings
    settings = { ...DEFAULT_SETTINGS, ...(msg.settings || {}) }
    calc.clearCache()
    if (!settingsReceived || prev.currency !== settings.currency || prev.currencyInterval !== settings.currencyInterval) {
      currencies.schedule(settings)
    }
    settingsReceived = true
  } else if (msg.type === 'forget') {
    lastCalc.delete(msg.buf)
  } else if (msg.type === 'wait') {
    calc.wait()
  } else if (msg.type === 'cancel') {
    busy = null
    calc.cancel()
    next()
  } else if (msg.type === 'reload') {
    reported.clear()
    reloadUserDefs()
  } else if (msg.type === 'rates') {
    currencies.update().then((err) => {
      if (err) send({ type: 'error', message: `could not update exchange rates (${err})` })
    })
  }
})

reloadUserDefs()

// Finish what was asked before exiting when the editor closes stdin.
let closing = false
function maybeExit() {
  if (closing && !loadingDefs && !calc.busy && queue.size === 0) {
    currencies.stop()
    calc.close()
    process.exit(0)
  }
}
rl.on('close', () => {
  closing = true
  maybeExit()
})
