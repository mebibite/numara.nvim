// Narrows what document text can reach through Numara's `nerdamer` and `formulajs` to their
// maths, so an expression can't get from there to JavaScript code.
//
// Numara exposes nerdamer unwrapped. Its core API includes getCore() (nerdamer's internals),
// global state (set, setVar, setFunction, …) and Expression.buildFunction(args), which passes
// args to `new Function` unchecked: an array of strings from a formulajs result was enough to
// run arbitrary code. Only the operations below are reachable now, on nerdamer and on the
// expressions it returns. Import this module after vendor/numara-core/evaluator.js.
import { factory } from 'mathjs'
import nerdamer from 'nerdamer-prime'
import { math } from '../vendor/numara-core/mathInstance.js'

// nerdamer.<name>(…): its maths functions and the Algebra, Calculus, Solve and Extra modules.
// Left out: the core API (state, parser, internals), print (console output), useAlgebraDiv and
// useParserDiv (switch global behaviour), setEquation (global state).
export const NERDAMER_FUNCTIONS = new Set(
  `cos sin tan sec csc cot acos asin atan arccos arcsin arctan asec acsc acot atan2 acoth asech
  acsch sinh cosh tanh asinh sech csch coth acosh atanh log10 log2 log1p exp radians degrees min
  max erf floor ceil trunc Si step rect sinc tri sign Ci Ei Shi Chi Li fib fact factorial
  continuedFraction dfactorial gamma_incomplete round scientific mod pfactor vector matrix
  NerdamerSet imatrix parens sqrt cbrt nthroot log expand abs invert determinant size transpose
  dot cross vecget vecset vectrim matget matset matgetrow matsetrow matgetcol matsetcol rationalize
  IF isIn realpart imagpart conjugate arg polarform rectform sort integer_part union contains
  intersection difference intersects isSubset primes diff sum product integrate defint S C limit
  coeffs factor simplify gcd lcm roots divide div partfrac deg line sqcomp solveEquations solve
  laplace ilt mean median mode smpvar variance smpstdev stdev zscore convertToLaTeX
  convertFromLaTeX`.split(/\s+/)
)

// expression.<name>(…). Left out: buildFunction (compiles to JS), each and operation (hand out
// internals), and the `symbol` property.
export const EXPRESSION_METHODS = new Set(
  `text latex toTeX toString valueOf toDecimal evaluate expand sub add subtract multiply divide pow
  eq lt gt gte lte numerator denominator variables contains hasFunction isNumber isInfinity
  isImaginary isFraction isPolynomial`.split(/\s+/)
)

const Expression = Object.getPrototypeOf(nerdamer('x')).constructor
const PASSTHROUGH_SYMBOLS = new Set([Symbol.toPrimitive, Symbol.toStringTag])

const safeExpressions = new WeakMap()

/** Wraps nerdamer results: expressions expose only EXPRESSION_METHODS; arrays are wrapped item by item. */
function wrap(value) {
  if (value instanceof Expression) return safeExpression(value)
  if (Array.isArray(value)) return value.map(wrap)
  return value
}

function safeExpression(expr) {
  let safe = safeExpressions.get(expr)
  if (safe) return safe
  safe = new Proxy(expr, {
    get(target, prop) {
      if (typeof prop === 'symbol') return PASSTHROUGH_SYMBOLS.has(prop) ? target[prop] : undefined
      // For math.js's own type checks (x.constructor.prototype.isMatrix, …); document text can't
      // read it, math.js refuses `constructor` in expressions.
      if (prop === 'constructor') return target.constructor
      if (!EXPRESSION_METHODS.has(prop)) return undefined
      return (...args) => wrap(target[prop](...args))
    },
    has: (target, prop) => EXPRESSION_METHODS.has(prop),
    set: () => false,
    defineProperty: () => false,
    deleteProperty: () => false,
    getOwnPropertyDescriptor: () => undefined,
    ownKeys: () => [],
    setPrototypeOf: () => false
  })
  safeExpressions.set(expr, safe)
  return safe
}

function safeNerdamer(...args) {
  return wrap(nerdamer(...args))
}
for (const name of NERDAMER_FUNCTIONS) {
  if (typeof nerdamer[name] === 'function') {
    const fn = nerdamer[name]
    safeNerdamer[name] = (...args) => wrap(fn(...args))
  }
}
Object.freeze(safeNerdamer)

// formulajs.<NAME>(…) and formulajs.<NAME>.<SUB>(…) (NORM.DIST, …), as Numara wraps them;
// anything that isn't a spreadsheet function (formulajs.utils) is dropped.
function onlyFunctions(obj) {
  const out = {}
  for (const [key, val] of Object.entries(obj)) {
    if (key === 'utils') continue
    if (typeof val === 'function') out[key] = val
    else if (val && typeof val === 'object') {
      const sub = onlyFunctions(val)
      if (Object.keys(sub).length) out[key] = Object.freeze(sub)
    }
  }
  return out
}
const safeFormulajs = Object.freeze(onlyFunctions(math.formulajs))

// As a factory, like Numara's import: math.js would otherwise flatten the objects into its namespace.
math.import(factory('nerdamer', [], () => safeNerdamer), { override: true })
math.import(factory('formulajs', [], () => safeFormulajs), { override: true })

/** formulajs keys for autocomplete, without the dropped ones. */
export const safeFormulajsKeys = Object.keys(safeFormulajs)
