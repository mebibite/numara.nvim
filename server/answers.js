// Numara's engine returns one HTML snippet per line (vendor/numara-core/formatter.js):
//   <span class="answer" data-answer="…">…</span>          an answer
//   <a class="pageLink answer" data-answer="…">…</a>        a page("…") object
//   <button class="plotButton answer" data-plot="…">…</button>  a plottable function
//   <a class="lineError" data-error="…">…</a>               an error
// This turns them into plain values for the editor.
import { CLASS_LINE_ERROR_LINK } from '../vendor/numara-core/constants.js'

const ENTITIES = { '&amp;': '&', '&lt;': '<', '&gt;': '>', '&quot;': '"', '&#39;': "'", '&#039;': "'" }
const unescapeHTML = (str) => str.replace(/&(?:amp|lt|gt|quot|#0?39);/g, (m) => ENTITIES[m])

function attr(html, name) {
  const m = html.match(new RegExp(`${name}="([^"]*)"`))
  return m ? unescapeHTML(m[1]) : null
}

/**
 * @param {string} html
 * `copy` is what Numara copies (data-answer / data-plot): the engine formats it separately, so
 * it follows the copyThouSep setting rather than what is displayed.
 * @returns {{kind: 'empty'|'answer'|'error'|'plot', text: string, copy?: string, error?: string}}
 */
export function parseAnswer(html) {
  if (!html) return { kind: 'empty', text: '' }
  if (html.includes(`class="${CLASS_LINE_ERROR_LINK}"`)) {
    return { kind: 'error', text: '', error: (attr(html, 'data-error') ?? '').replace(/^Error:\s*/, '') }
  }
  if (/class="[^"]*plotButton/.test(html)) {
    const plot = attr(html, 'data-plot') ?? ''
    return { kind: 'plot', text: plot, copy: plot }
  }
  const text = unescapeHTML(html.replace(/<[^>]*>/g, '').trim())
  return { kind: 'answer', text, copy: attr(html, 'data-answer') ?? text }
}
