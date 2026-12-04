// Runs Numara's engine in a worker thread, like Numara's src/js/calc/calc.worker.js, so a slow
// line never blocks the editor and can be abandoned.
import * as formulajs from '@formulajs/formulajs'
import { DateTime } from 'luxon'
import { all, create } from 'mathjs'
import nerdamer from 'nerdamer-prime'
import { parentPort } from 'node:worker_threads'
import { clearEvaluationCache, runCalculation } from '../vendor/numara-core/evaluator.js'
import { applyUdfuToMath, compileUdfItems, compileUduItems } from '../vendor/numara-core/udfu.js'
import { parseAnswer } from './answers.js'
import { safeFormulajsKeys } from './hardening.js' // after evaluator.js: narrows nerdamer/formulajs

// stdout is the editor protocol: keep anything user code prints off it. Numara reports broken
// user-defined functions/units with console.error; those are checked item by item by
// 'validate' instead, so the rest is passed on.
let problems = []
for (const level of ['log', 'info', 'warn', 'debug']) console[level] = () => {}
console.error = (...args) => {
  const text = args.map((a) => (a instanceof Error ? a.message : String(a))).join(' ')
  if (!text.startsWith('applyUdfu')) problems.push(text)
}

parentPort.postMessage({ type: 'formulajs', keys: safeFormulajsKeys })

/**
 * Find which definitions fail: on a scratch math.js instance, apply the list the way Numara
 * applies it (all at once, so later items may use earlier ones) growing one item at a time;
 * the item that makes a prefix fail is the broken one. Returns [{index, message}].
 */
function validate(kind, items, currencies) {
  const math = create(all)
  for (const code of Object.keys(currencies || {})) {
    try {
      math.createUnit(code, { aliases: [code.toLowerCase()] })
    } catch {
      // Conflicts with a built-in unit; Numara skips these as well.
    }
  }
  const libs = { luxon: DateTime, nerdamer, formulajs }
  const state = { previouslyCreatedUnits: [] }
  const errors = []
  const isFunc = kind === 'func'
  const good = []
  items.forEach((item, index) => {
    const candidate = [...good, item]
    try {
      const source = isFunc ? compileUdfItems(candidate) : compileUduItems(candidate)
      applyUdfuToMath(math, source, isFunc, state, libs)
      good.push(item)
    } catch (err) {
      errors.push({ index, message: String(err?.message || err) })
    }
  })
  return errors
}

parentPort.on('message', (msg) => {
  if (msg.type === 'calculate') {
    const { taskId, ...payload } = msg
    problems = []
    try {
      const result = runCalculation(payload)
      parentPort.postMessage({
        type: 'result',
        taskId,
        answers: result.answers.map(parseAnswer),
        scope: result.serializedScope,
        scopeProperties: result.scopeProperties,
        scopeTypes: result.scopeTypes,
        udfList: result.udfList,
        uduList: result.uduList,
        problems
      })
    } catch (err) {
      parentPort.postMessage({ type: 'result', taskId, error: String(err?.message || err) })
    }
  } else if (msg.type === 'validate') {
    parentPort.postMessage({ type: 'validated', id: msg.id, errors: validate(msg.kind, msg.items, msg.currencies) })
  } else if (msg.type === 'clearCache') {
    clearEvaluationCache()
  }
})
