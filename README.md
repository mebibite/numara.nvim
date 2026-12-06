# numara.nvim

[![CI](https://github.com/mebibite/numara.nvim/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/mebibite/numara.nvim/actions/workflows/ci.yml)

[Numara](https://github.com/bornova/numara-calculator) calculator in Neovim. An unofficial plugin, Numara is made by Timur Atalay.

- **`numara` files** (`*.numara`, `*.calc`): the whole buffer is a page.
- **Markdown**: only ` ```numara ` and ` ```calc ` blocks are calculated; prose is ignored.

````markdown
# Trip notes

```numara
flight = $420                                    │ $420.00
hotel = 3 * €95                                  │ €285.00
food = 5 * €40                                   │ €200.00
```

Some prose in between.

```calc
flight + hotel + food in EUR                     │ €867.20
line4 / 3                                        │ $140.00
```
````

All blocks in a file form one page: later blocks see earlier variables, and `lineN` is the
buffer line number. Rows outside blocks count as blank lines.

## Install

Needs Neovim 0.10+ and Node 22+ on your `PATH` (or set `node` in `setup()`). Nothing else: the
server ships prebuilt in `dist/`, so there is no `npm install` or build step.

With [lazy.nvim](https://github.com/folke/lazy.nvim) or LazyVim, e.g. in
`~/.config/nvim/lua/plugins/numara.lua`:

```lua
return {
  "mebibite/numara.nvim",
  ft = { "numara", "markdown" },
  -- Register *.numara / *.calc at startup so opening one loads the plugin on a cold session.
  init = function()
    vim.filetype.add({ extension = { numara = "numara", calc = "numara" } })
  end,
  opts = {},
}
```

Any other plugin manager works the same way, as does a plain `git clone` into a `pack/*/start`
folder. The plugin calls `setup()` itself with the defaults; call it again to change options.

Run `:checkhealth numara` if nothing shows up.

## Options

```lua
require("numara").setup({
  filetypes = { "numara" },   -- whole buffer is a page
  fenced    = { "markdown" }, -- only ```numara blocks (```{numara} also works)
  languages = { "numara", "calc" }, -- fence languages calculated in those filetypes
  column    = "right_align",  -- or "block": just right of each block's widest line
  separator = "│ ",
  errors    = true,           -- show error text in the column
  debounce  = 60,             -- ms
  node      = "node",
  offline   = false,          -- don't fetch exchange rates
  sandbox   = true,           -- confine the Node server, see Security
  settings  = {},             -- Numara settings, e.g. { precision = "4", notation = "fixed" }
  omnifunc  = true,           -- set 'omnifunc' in attached buffers that have none
  highlights = {},            -- override highlight groups, see Highlighting
  fold      = true,           -- fold `# Heading` sections like Numara (numara/calc files)
  tips      = true,           -- K shows Numara's keyword tip (numara/calc files)
})
```

`settings` takes Numara's own setting names; anything left out uses Numara's defaults
(`vendor/numara-core/defaultSettings.js`), including `currency` and `currencyInterval` for
exchange rates (fetched on start, cached in `stdpath("cache")/numara`).

User-defined functions and units go in `stdpath("config")/numara/functions.json` and
`units.json`, in the same shape Numara stores them (its `udfItems` / `uduItems`); saving
either file in Neovim reloads them. A definition that doesn't compile is skipped (the rest
still work) and shown as a diagnostic on its line in the file:

```json
[{ "name": "double", "params": "(x)", "body": "x * 2" },
 { "name": "vat", "params": "", "body": "0.21" }]
```

```json
[{ "name": "sprint", "definition": "2 weeks", "aliases": "sprints", "prefixes": "none" }]
```

## Autocomplete

Numara's hint list, with Numara's rules: functions, constants, units, keywords, currencies,
your variables and `lineN` for lines above the cursor, user functions and units, `DateTime.`
and `formulajs.` members, object and `page("…")` members after a dot, and page names inside
`page("`. With [blink.cmp](https://github.com/saghen/blink.cmp) (LazyVim's default), add
this spec next to the plugin's:

```lua
{
  "saghen/blink.cmp",
  opts = {
    sources = {
      providers = { numara = { name = "Numara", module = "numara.blink" } },
      per_filetype = { numara = { "numara" }, markdown = { "numara", inherit_defaults = true } },
    },
  },
}
```

Without it, `<C-x><C-o>` uses the same list. Each request returns at most 100 items, in
Numara's order, and blink asks again as you type, so matching stays Numara's prefix match
rather than blink's fuzzy one.

## Tips and folding

In numara and calc files, `K` shows what Numara shows when hovering a word: a function's
description and syntax, a variable's or `lineN`'s value, a unit's kind, a currency's name, a
keyword's meaning. `:Numara tip` does the same anywhere, including Markdown blocks. Set
`tips = false` to keep `K` for something else.

Sections fold like Numara: a `# Heading` (up to `######`, also `// # Heading`) folds everything
until the next heading of the same or a higher level, or a line with just `#`. Nothing starts
folded. `fold = false` leaves your fold settings alone.

## Highlighting

Numara's own syntax mode (`src/js/editor/mode.js`, ported to `server/highlight.js`) colours the
page, including ` ```numara ` / ` ```calc ` blocks in Markdown. Like Numara, it works from the
last calculation: a word is a variable, unit, function, currency, `lineN`… depending on what the
page defines. Any `#` or `//` outside a string starts a comment. `settings = { syntax = false }`
turns it off, as in Numara. Edited lines are recoloured straight away from the last
calculation's scope; the next result then corrects anything that depended on the edit.

Each group links to a standard Neovim group, so your colorscheme decides the colours:

| Group | Links to | Tokens |
|---|---|---|
| `NumaraAnswer` | `Number` | answer column |
| `NumaraPlot` | `Function` | `ƒ` for plottable lines |
| `NumaraError` | `DiagnosticVirtualTextError` | error text in the column |
| `NumaraSeparator` | `NonText` | the `│ ` before answers |
| `NumaraComment` | `Comment` | `# …`, `// …` |
| `NumaraNumber` | `Number` | `12`, `0x1f`, `1e3` |
| `NumaraOperator` | `Operator` | `+ - * / = , . : % …` |
| `NumaraText` | (none) | strings, unknown words |
| `NumaraVariable` | `Identifier` | your variables, object/page members |
| `NumaraKeyword` | `Keyword` | `ans`, `total`, `subtotal`, `avg`, `now`, `today`, `lineN` |
| `NumaraFunction` | `Function` | math.js and user functions, `DateTime`, `nerdamer`, `formulajs` |
| `NumaraConstant` | `Constant` | `pi`, `e`, … |
| `NumaraUnit` | `Type` | built-in and user units |
| `NumaraCurrency` | `Special` | `€`, `USD`, `eur`, … |
| `NumaraExcel` | `Function` | `formulajs.SUM`, … |

Override any of them in `setup()` with a group to link to or a full definition; overrides are
reapplied after every `:colorscheme`:

```lua
highlights = {
  NumaraUnit = "String",
  NumaraAnswer = { fg = "#1eb5f0", bold = true }, -- Numara's own answer blue
},
```

## Commands

| Command | |
|---|---|
| `:Numara` / `:Numara toggle [full\|fenced]` | show or hide the column in this buffer, any filetype |
| `:Numara yank` | yank the current line's answer as Numara copies it: no thousands separators unless `copyThouSep` (honours `"x` registers) |
| `:Numara tip` | Numara's keyword tip for the word under the cursor |
| `:Numara reload` | re-read settings, functions and units |
| `:Numara restart` | restart the Node server |
| `:Numara rates` | update exchange rates now |

`page("Name")` reads variables from any other attached buffer (named after its file, without
extension), including unsaved edits. A line that runs past the timeout asks whether to wait
or comment it out, as Numara does.

## How it works

```
lua/numara/init.lua     attach, debounce, builds the engine's lines, renders extmarks
lua/numara/blocks.lua   finds ```numara / ```calc blocks (tree-sitter, line scan fallback)
lua/numara/complete.lua autocomplete requests; omnifunc
lua/numara/blink.lua    blink.cmp source
lua/numara/tips.lua     keyword tips in a float
lua/numara/folding.lua  port of Numara's section folding
lua/numara/userdefs.lua diagnostics for functions.json / units.json
lua/numara/server.lua   spawns dist/index.js (or server/index.js), newline-delimited JSON
server/index.js         protocol, per-buffer queue, settings
server/calculator.js    worker thread + Numara's calcTimeout
server/worker.js        runs Numara's runCalculation
server/answers.js       Numara's answer HTML → text
server/hints.js         port of Numara's editor hints
server/highlight.js     port of Numara's syntax mode
server/tables.js        Numara's token tables (functions, units, currencies, …)
server/currencies.js    port of Numara's exchange rates
server/userdefs.js      functions.json / units.json → Numara's compilers, checked item by item
server/tips.js          port of Numara's keyword tooltips
server/hardening.js     limits what expressions reach through nerdamer and formulajs
vendor/numara-core/     Numara's src/js/core; update with scripts/sync-core.sh <commit>
dist/                   server/ + vendor/ + npm dependencies bundled by scripts/build.mjs
lua/numara/colors.lua   highlight groups (links to standard groups)
```

## Development

```sh
npm install      # engine dependencies (pinned to Numara's), esbuild, and the git hook below
npm run build    # rebuild dist/ by hand (the hook does it on commit)
npm test         # engine fits, versions are Numara's, dist/ up to date, security checks
nvim --headless -u NONE -l test/run.lua                  # against dist/
NUMARA_SOURCE=1 nvim --headless -u NONE -l test/run.lua  # against server/ directly
```

The plugin runs `dist/index.js` when it exists, otherwise `server/index.js` (which needs
`npm install`); `NUMARA_SOURCE=1` forces the sources. `:checkhealth numara` says which one is
used, with the engine commit and dependency versions. The Neovim tests use temporary config
folders, so they never touch your own. `scripts/sync-core.sh <commit>` updates the vendored
engine, pins Numara's dependency versions, rebuilds `dist/` and runs `npm test`.

`npm install` also points git at `.githooks/`. Its pre-commit hook rebuilds `dist/` whenever a
commit touches `server/`, `vendor/`, `package.json`, `package-lock.json` or the build script,
and adds the result to the commit. It builds from your working files, so leaving part of a
server change unstaged can still be bundled. CI fails if `dist/` is out of date anyway.

### Updates

Everything waits 3 days after a release before it's proposed:

- **Numara's engine** and the packages it pins (mathjs, luxon, formulajs, nerdamer-prime):
  `.github/workflows/sync-numara.yml` checks every Monday for a newer stable Numara release
  that's at least 3 days old, runs `scripts/sync-core.sh` for it with npm limited to packages
  published at least 3 days ago, and opens a PR. If the release pins a newer package, it waits
  for next week. It never moves to an older release.
- **esbuild and the GitHub Actions**: Dependabot version updates (`.github/dependabot.yml`),
  with a 3-day cooldown. The four engine packages are excluded there.
- **Security fixes**, including for packages the main ones bring along: Dependabot security
  updates, without delay.

Dependabot can't build, so `.github/workflows/dependabot-dist.yml` rebuilds `dist/` on its PRs
and pushes it back.

Both workflows run npm and the build in one job, with a read-only token and no secrets, and
push from a second job that runs none of the project's code and accepts only the files it
expects. They push with a token that the default `GITHUB_TOKEN` can't replace, since its pushes
don't run CI. Set it up as either:

- **A GitHub App** (preferred, its tokens expire after an hour): installed on this repository
  with Contents and Pull requests: read and write. Save its Client ID and private key as
  `NUMARA_APP_CLIENT_ID` and `NUMARA_APP_PRIVATE_KEY`.
- **A fine-grained token** for this repository with the same permissions, saved as
  `DIST_PUSH_TOKEN`.

Save the secrets twice: as Actions secrets (for the Numara sync) and as Dependabot secrets
(for the `dist/` rebuild). Also, in the branch protection for `main`, require the CI checks
before merging: `dist/` diffs are hidden in reviews, and CI's rebuild comparison is what proves
`dist/` matches the source.

## Security

Calculating a page means running its text through Numara's engine (math.js with nerdamer,
formula.js and Luxon) in Node, and opening a Markdown file calculates its ` ```numara `
blocks. So a file from someone else is untrusted input. Two layers keep it from doing more
than maths:

- **The engine's own sandbox.** math.js refuses access to `constructor`, `__proto__` and the
  like. Numara exposes nerdamer to expressions unwrapped, and its `buildFunction` and core API
  are a way out of that sandbox, so `server/hardening.js` limits what expressions can reach
  through `nerdamer` and `formulajs` to their maths.
- **Node's permission model** (Node 22.13+; the experimental one on 22.0–22.12): the server
  can read only the plugin, your `numara` config folder and its cache folder, and write only
  the cache. It can't start programs or load native add-ons. Node doesn't promise this holds
  against malicious code, so it's a backstop, not a guarantee. Network access stays open for
  exchange rates; on Node 25+ it's closed too when `offline = true`.

`:checkhealth numara` shows whether the permission model is active; `sandbox = false` turns it
off. Code generation from strings (`eval`, `new Function`) is deliberately left allowed:
nerdamer compiles formulas to JavaScript for numerical integration and solving, and blocking it
makes those fail or return wrong answers.
Exchange rates from the network (and the cache) are checked before use. Your own
`functions.json` and `units.json` run with the server's rights; they're as trusted as your
`init.lua`.

The sandbox checks in `test/run.lua` keep this from regressing.

## License

MIT, see [LICENSE](LICENSE). The vendored Numara engine is MIT as well
([vendor/numara-core/LICENSE](vendor/numara-core/LICENSE)). The bundled npm packages keep
their own licences (MIT, Apache-2.0 and Unlicense), collected in
[dist/THIRD_PARTY_LICENSES.txt](dist/THIRD_PARTY_LICENSES.txt).
