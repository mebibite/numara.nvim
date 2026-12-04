// User-defined functions and units, stored as Numara stores them (its udfItems / uduItems):
//
// functions.json  [{ "name": "double", "params": "(x)", "body": "x * 2" },
//                  { "name": "vat", "params": "", "body": "0.21" }]
// units.json      [{ "name": "sprint", "definition": "2 weeks", "aliases": "sprints", "prefixes": "none" }]
//
// and compiled with Numara's own compilers. Problems carry a line so the editor can show them
// as diagnostics in the file.
import fs from 'node:fs'
import path from 'node:path'
import { compileUdfItems, compileUduItems } from '../vendor/numara-core/udfu.js'

const lineOf = (text, pos) => text.slice(0, pos).split('\n').length - 1

/** 0-based line of each top-level item's "name" key, in order. */
function itemLines(text) {
  const lines = []
  const re = /"name"\s*:/g
  let m
  while ((m = re.exec(text))) lines.push(lineOf(text, m.index))
  return lines
}

/** @returns {{file, kind, items: object[], lines: number[], problems: {line, message}[]}} */
function readFile(dir, name, kind) {
  const file = path.join(dir, name)
  const out = { file, kind, items: [], lines: [], problems: [] }
  let text
  try {
    text = fs.readFileSync(file, 'utf8')
  } catch {
    return out // no file: nothing defined
  }
  let parsed
  try {
    parsed = JSON.parse(text)
  } catch (err) {
    const pos = Number(String(err.message).match(/position (\d+)/)?.[1])
    out.problems.push({ line: Number.isFinite(pos) ? lineOf(text, pos) : 0, message: err.message })
    return out
  }
  if (!Array.isArray(parsed)) {
    out.problems.push({ line: 0, message: 'Expected a JSON array of definitions' })
    return out
  }
  const lines = itemLines(text)
  parsed.forEach((item, i) => {
    const line = lines[i] ?? 0
    if (!item || typeof item !== 'object' || typeof item.name !== 'string' || !item.name.trim()) {
      out.problems.push({ line, message: 'Each definition needs a "name"' })
      return
    }
    out.items.push(item)
    out.lines.push(line)
  })
  return out
}

/**
 * Read both files and check every item with `validate(kind, items) → [{index, message}]`.
 * Broken items are left out, so one mistake doesn't disable the rest.
 * @returns {Promise<{udf: string, udu: string, files: {file, problems}[]}>}
 */
export async function loadUserDefs(dir, validate) {
  if (!dir) return { udf: '', udu: '', files: [] }
  const files = [readFile(dir, 'functions.json', 'func'), readFile(dir, 'units.json', 'unit')]
  for (const f of files) {
    const errors = f.items.length ? await validate(f.kind, f.items) : []
    const bad = new Set()
    for (const { index, message } of errors) {
      bad.add(index)
      f.problems.push({ line: f.lines[index], message: `${f.items[index].name}: ${message}` })
    }
    f.items = f.items.filter((_, i) => !bad.has(i))
  }
  return {
    udf: compileUdfItems(files[0].items),
    udu: compileUduItems(files[1].items),
    files: files.map(({ file, problems }) => ({ file, problems }))
  }
}
