// Checks the vendored Numara engine (scripts/sync-core.sh) still has what the server uses, and
// that the installed engine dependencies are the versions Numara pins. Run: npm test
import assert from 'node:assert/strict'
import fs from 'node:fs'
import test from 'node:test'

const root = new URL('..', import.meta.url)
const read = (p) => fs.readFileSync(new URL(p, root), 'utf8')

test('COMMIT names a full commit', () => {
  assert.match(read('vendor/numara-core/COMMIT').trim(), /^[0-9a-f]{40}$/)
})

test('extracted tables have the expected shape', async () => {
  const { DEFAULT_SETTINGS } = await import('../vendor/numara-core/defaultSettings.js')
  for (const key of ['syntax', 'currency', 'currencyInterval', 'calcTimeout', 'copyThouSep', 'thouSep', 'precision', 'keywordTips']) {
    assert.ok(key in DEFAULT_SETTINGS, `DEFAULT_SETTINGS.${key}`)
  }
  const { DEFAULTS } = await import('../vendor/numara-core/currencyDefaults.js')
  assert.deepEqual(Object.keys(DEFAULTS.USD).sort(), ['name', 'symbol'])
  assert.ok(Object.keys(DEFAULTS).length > 20)
  const { keywords } = await import('../vendor/numara-core/hintKeywords.js')
  assert.ok(keywords.length >= 5)
  for (const k of keywords) {
    assert.equal(typeof k.text, 'string')
    assert.equal(typeof k.desc, 'string')
  }
  assert.ok(keywords.some((k) => k.text === 'total'))
})

test('core exports the server imports', async () => {
  const expected = {
    'constants.js': ['CLASS_LINE_ERROR_LINK', 'isInternalScopeKey'],
    'evaluator.js': ['runCalculation', 'clearEvaluationCache', 'formulajsKeys'],
    'udfu.js': ['applyUdfuToMath', 'compileUdfItems', 'compileUduItems'],
    'mathInstance.js': ['math', 'hasBuiltinConflict'],
    'preprocessor.js': ['stripComments', 'stripLeadingColonLabel'],
    'utils.js': ['escapeRegExp', 'findPageByRef', 'isCommaDecimal']
  }
  for (const [file, names] of Object.entries(expected)) {
    const mod = await import(`../vendor/numara-core/${file}`)
    for (const name of names) assert.ok(mod[name] !== undefined, `${file} exports ${name}`)
  }
})

test('the engine still returns HTML the answer parser understands', async () => {
  const { runCalculation } = await import('../vendor/numara-core/evaluator.js')
  const { DEFAULT_SETTINGS } = await import('../vendor/numara-core/defaultSettings.js')
  const { parseAnswer } = await import('../server/answers.js')
  const { answers } = runCalculation({
    activePage: 'test',
    lines: ['1000 * 2', '1 +', 'f(x) = x^2', ''],
    settings: { ...DEFAULT_SETTINGS, lineErrors: true },
    currencies: {}
  })
  const parsed = answers.map(parseAnswer)
  assert.deepEqual(parsed[0], { kind: 'answer', text: '2,000', copy: '2000' })
  assert.equal(parsed[1].kind, 'error')
  assert.ok(parsed[1].error.length > 0)
  assert.equal(parsed[2].kind, 'plot')
  assert.equal(parsed[3].kind, 'empty')
})

test('installed engine dependencies match the pinned versions', () => {
  const pkg = JSON.parse(read('package.json'))
  for (const [dep, version] of Object.entries(pkg.dependencies)) {
    const installed = JSON.parse(read(`node_modules/${dep}/package.json`)).version
    assert.equal(installed, version, `${dep} installed ${installed}, pinned ${version}: run npm install`)
  }
})

test('dist/ was built from the current engine and dependencies (npm run build)', (t) => {
  if (!fs.existsSync(new URL('dist/index.js', root))) return t.skip('no dist/ yet')
  const head = read('dist/index.js').split('\n', 6).join('\n')
  const pkg = JSON.parse(read('package.json'))
  assert.match(head, new RegExp(`// numara-core ${read('vendor/numara-core/COMMIT').trim()}\\n`), 'engine commit: run npm run build')
  const deps = Object.keys(pkg.dependencies).map((d) => `${d}@${pkg.dependencies[d]}`).join(' ')
  assert.match(head, new RegExp(`// dependencies ${deps.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}\\n`), 'dependency versions: run npm run build')
  assert.ok(fs.existsSync(new URL('dist/worker.js', root)), 'dist/worker.js')
  assert.ok(fs.existsSync(new URL('dist/THIRD_PARTY_LICENSES.txt', root)), 'dist/THIRD_PARTY_LICENSES.txt')
})
