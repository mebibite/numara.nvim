-- Headless check: nvim --headless -u NONE -l test/run.lua
-- Isolate config/cache (functions.json, rates) so the test never touches your own.
local tmp = vim.fn.tempname()
vim.env.XDG_CONFIG_HOME, vim.env.XDG_DATA_HOME, vim.env.XDG_CACHE_HOME = tmp .. "/c", tmp .. "/d", tmp .. "/k"
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)
vim.cmd("filetype plugin on | syntax on")
vim.cmd("runtime plugin/numara.lua | runtime ftdetect/numara.lua")
-- User definitions in Numara's own item format.
local defs = vim.fn.stdpath("config") .. "/numara"
vim.fn.mkdir(defs, "p")
vim.fn.writefile({
  "[",
  '  { "name": "double", "params": "(x)", "body": "x * 2" },',
  '  { "name": "broken", "params": "(x)", "body": "x *** )" },',
  '  { "name": "spin", "params": "()", "body": "while (true) {}" },',
  -- JavaScript bodies run with the server's rights: the sandbox must stop these.
  [[  { "name": "shell", "params": "()", "body": "process.getBuiltinModule('child_process').execSync('true')" },]],
  [[  { "name": "peek", "params": "()", "body": "process.getBuiltinModule('fs').readFileSync('/etc/hostname', 'utf8')" }]],
  "]",
}, defs .. "/functions.json")
vim.fn.writefile({ '[{ "name": "sprint", "definition": "2 weeks", "aliases": "sprints", "prefixes": "none" }]' }, defs .. "/units.json")
require("numara").setup({ offline = true })
local ns = vim.api.nvim_get_namespaces().numara
local failures = 0

local function marks(buf)
  local out = {}
  if vim.api.nvim_get_current_buf() ~= buf then
    return out
  end
  for row, cell in pairs(require("numara").layout(0)) do
    out[row] = cell.text
  end
  return out
end

local function cols()
  local out = {}
  for row, cell in pairs(require("numara").layout(0)) do
    out[row] = cell.col or "eol"
  end
  return out
end

local function wait_for(buf, row)
  vim.wait(8000, function()
    return marks(buf)[row] ~= nil
  end, 20)
  return marks(buf)
end

local function expect(name, got, want)
  if vim.deep_equal(got, want) then
    print("ok   " .. name)
  else
    failures = failures + 1
    print("FAIL " .. name .. "\n  got  " .. vim.inspect(got) .. "\n  want " .. vim.inspect(want))
  end
end

-- Markdown: only ```numara rows are calculated; variables and lineN cross blocks.
local md = tmp .. "/Trip.md"
vim.fn.mkdir(tmp, "p")
vim.fn.writefile({
  "# Trip notes",
  "Prose 1 + 1 is not calculated.",
  "```numara",
  "flight = 420",
  "hotel = 3 * 95",
  "```",
  "```python",
  "x = 2 * 2",
  "```",
  "- in a list:",
  "  ```numara",
  "  flight + hotel",
  "  line4 * 2",
  "  ```",
  "```calc",
  "line13 + 1",
  "```",
}, md)
vim.cmd("edit " .. md)
local buf = vim.api.nvim_get_current_buf()
expect("markdown attaches in fenced mode", require("numara").attached(buf), true)
expect("markdown answers", wait_for(buf, 16), { [4] = "420", [5] = "285", [12] = "705", [13] = "840", [16] = "841" })

-- Live update after an edit.
vim.api.nvim_buf_set_lines(buf, 3, 4, false, { "flight = 500" })
vim.wait(8000, function()
  return marks(buf)[12] == "785"
end, 20)
expect("recalculates after edit", marks(buf)[12], "785")

-- One shared column; it moves left when a wider answer appears and back when it goes.
local textw = vim.fn.getwininfo(vim.api.nvim_get_current_win())[1].width
  - vim.fn.getwininfo(vim.api.nvim_get_current_win())[1].textoff
local c = cols()
expect("shared column", { c[4], c[5], c[12], c[13] }, { textw - 5 - 2, textw - 5 - 2, textw - 5 - 2, textw - 5 - 2 })
vim.api.nvim_buf_set_lines(buf, 4, 5, false, { "hotel = 3 * 95 * 1000000" })
vim.wait(8000, function()
  return marks(buf)[5] == "285,000,000"
end, 20)
c = cols()
expect("column widens for the widest answer", { c[4], c[5], c[13] }, { textw - 11 - 2, textw - 11 - 2, textw - 11 - 2 })
vim.api.nvim_buf_set_lines(buf, 4, 5, false, { "hotel = 3 * 95" })
vim.wait(8000, function()
  return marks(buf)[5] == "285"
end, 20)
expect("and narrows again", cols()[4], textw - 5 - 2)

-- Line scan fallback finds the same blocks.
local scanned = require("numara.blocks").scan(vim.api.nvim_buf_get_lines(buf, 0, -1, false))
expect("line scan fallback", scanned, { { first = 3, last = 4 }, { first = 11, last = 12 }, { first = 15, last = 15 } })

-- A .numara file is a page in full mode, and can read the markdown page via page().
local num = tmp .. "/Budget.numara"
vim.fn.writefile({ "t = page(\"Trip\")", "t.flight * 2", "", "5 ft to cm", "1 +" }, num)
vim.cmd("edit " .. num)
local nbuf = vim.api.nvim_get_current_buf()
expect("numara filetype", vim.bo[nbuf].filetype, "numara")
expect(".calc files are numara", vim.filetype.match({ filename = "notes.calc" }), "numara")
local m = wait_for(nbuf, 5)
expect("full mode + page()", { m[2], m[4] }, { "1,000", "152.4 cm" })
expect("errors shown", (m[5] or ""):match("SyntaxError") ~= nil, true)

-- Autocomplete (Numara's hint rules): lineN only above the cursor, page names, page members.
local complete = require("numara.complete")
local function hints(b, row, text)
  vim.api.nvim_buf_set_lines(b, row, row, false, { text })
  local got, done
  complete.request(b, row, #text, function(r)
    got, done = r, true
  end)
  vim.wait(8000, function()
    return done
  end, 10)
  vim.api.nvim_buf_set_lines(b, row, row + 1, false, {})
  local out = {}
  for _, it in ipairs(got and got.list or {}) do
    out[it.text] = it.kind
  end
  return got and out, got
end
local h = hints(nbuf, 5, "x = line")
expect("lineN above the cursor", { h.line2, h.line4, h.line6 }, { "line", "line", nil })
h = hints(nbuf, 2, "line")
expect("no lineN below the cursor", { h.line2, h.line4 }, { "line", nil })
expect("functions", hints(nbuf, 5, "sqr").sqrt, "function")
expect("markdown variables", hints(buf, 4, "fli").flight, "variable")
local _, r = hints(nbuf, 5, 'page("Tr')
expect("page names", { r.list[1] and r.list[1].text, r.from, r.to }, { "Trip", 6, 8 })
expect("page members after a dot", hints(nbuf, 5, "t.ho")["t.hotel"], "variable")
expect("DateTime statics", hints(nbuf, 5, "DateTime.fromIS")["DateTime.fromISO"], "datetime")
expect("nothing in markdown prose", hints(buf, 1, "line"), nil)

vim.api.nvim_win_set_cursor(0, { 4, 0 })
vim.cmd("Numara yank")
expect(":Numara yank", vim.fn.getreg('"'), "152.4 cm")
vim.api.nvim_win_set_cursor(0, { 2, 0 })
vim.cmd("Numara yank")
expect("yank copies Numara's copy value (no separators)", { marks(nbuf)[2], vim.fn.getreg('"') }, { "1,000", "1000" })

-- Keyword tips (Numara's hover text), for the token under the cursor.
local function tip_at(row, col)
  local got, done
  require("numara.tips").request(nbuf, row, col, function(t)
    got, done = t, true
  end)
  vim.wait(8000, function()
    return done
  end, 10)
  return got
end
vim.api.nvim_buf_set_lines(nbuf, 5, 5, false, { "sqrt(t.flight) + line2 + total + 3 km" })
local t1, t2 = tip_at(5, 1), tip_at(5, 7)
local t3, t4, t5 = tip_at(5, 18), tip_at(5, 27), tip_at(5, 35)
expect("function tip", { t1 and t1.text:match("square root") ~= nil, t1 and t1.code }, { true, { "sqrt(x)" } })
expect("page member tip shows its value", t2 and t2.text, "500")
expect("lineN tip shows its value", t3 and t3.text, "1,000")
expect("keyword tip", t4 and t4.text, "Total of previous line values")
expect("unit tip", t5 and t5.text, "Length unit")
expect("no tip on an operator", tip_at(5, 15), nil)
vim.api.nvim_buf_set_lines(nbuf, 5, 6, false, {})

vim.api.nvim_buf_set_lines(nbuf, 5, 5, false, { "double(21)", "3 sprints to days" })
vim.wait(8000, function()
  return marks(nbuf)[7] ~= nil
end, 20)
expect("user functions and units", { marks(nbuf)[6], marks(nbuf)[7] }, { "42", "42 days" })
expect("user function hint", hints(nbuf, 7, "dou").double, "udf")

-- A broken definition is skipped (the others still work) and shown in its file.
local fbuf = vim.fn.bufadd(defs .. "/functions.json")
vim.fn.bufload(fbuf)
vim.api.nvim_exec_autocmds("BufReadPost", { buffer = fbuf })
expect("definition diagnostics", require("numara.userdefs").get(fbuf), { { 2, "broken: Unexpected token '*'" } })

-- Highlighting follows Numara's mode: any # or // starts a comment, lineN is a keyword, etc.
vim.api.nvim_buf_set_lines(nbuf, 7, 7, false, { "# OK", "#OK", "line4 * 2 ft in cm // c", 'x = "s # t"' })
vim.wait(8000, function()
  return #require("numara").highlights(nbuf, 11) > 0
end, 20)
local hls = require("numara").highlights
expect("'# OK' is a comment", hls(nbuf, 8), { { 0, 4, "NumaraComment" } })
expect("'#OK' is a comment", hls(nbuf, 9), { { 0, 3, "NumaraComment" } })
expect("tokens", hls(nbuf, 10), {
  { 0, 5, "NumaraKeyword" },
  { 6, 7, "NumaraOperator" },
  { 8, 9, "NumaraNumber" },
  { 10, 12, "NumaraUnit" },
  { 13, 15, "NumaraUnit" },
  { 16, 18, "NumaraUnit" },
  { 19, 23, "NumaraComment" },
})
expect("# inside a string is text", hls(nbuf, 11)[3], { 4, 11, "NumaraText" })
expect("groups link to standard ones", vim.api.nvim_get_hl(0, { name = "NumaraComment" }).link, "Comment")
require("numara").setup({ offline = true, highlights = { NumaraUnit = "String", NumaraAnswer = { fg = "#1eb5f0" } } })
expect("link override", vim.api.nvim_get_hl(0, { name = "NumaraUnit" }).link, "String")
expect("definition override", vim.api.nvim_get_hl(0, { name = "NumaraAnswer" }).fg, tonumber("1eb5f0", 16))
vim.cmd("colorscheme default")
expect("overrides survive :colorscheme", vim.api.nvim_get_hl(0, { name = "NumaraUnit" }).link, "String")
expect("defaults survive :colorscheme", vim.api.nvim_get_hl(0, { name = "NumaraComment" }).link, "Comment")

-- Edits recolour right away, and colours move with their lines.
local before = hls(nbuf, 10)
vim.api.nvim_buf_set_lines(nbuf, 0, 0, false, { "" })
expect("colours move with inserted lines", hls(nbuf, 11), before)
vim.api.nvim_buf_set_lines(nbuf, 0, 1, false, {})
require("numara").config.debounce = 5000 -- keep the recalculation away: only the quick path runs
vim.api.nvim_buf_set_lines(nbuf, 11, 11, false, { "sqrt(9) # new" })
vim.wait(1000, function()
  return #hls(nbuf, 12) > 0
end, 5)
require("numara").config.debounce = 60
expect("edited line is coloured before the recalculation", hls(nbuf, 12), {
  { 0, 4, "NumaraFunction" },
  { 4, 5, "NumaraText" },
  { 5, 6, "NumaraNumber" },
  { 6, 7, "NumaraText" },
  { 8, 13, "NumaraComment" },
})

-- Folding: Numara's sections, by header level, ending at `#` or the next header.
local folding = require("numara.folding")
expect("fold ranges", folding.ranges({
  "# A", "1", "## B", "2", "", "# C", "3", "#", "4", "// ## D", "5", "", "",
}), { { 1, 4 }, { 3, 4 }, { 6, 8 }, { 10, 11 } }) -- trailing blanks trimmed; the `#` line ends its section
expect("whole-buffer pages fold by section", { vim.wo.foldmethod, vim.wo.foldexpr }, { "expr", "v:lua.require'numara.folding'.foldexpr()" })
vim.api.nvim_buf_set_lines(nbuf, 0, -1, false, { "# Costs", "a = 1", "b = 2", "# Other", "c = 3" })
vim.cmd("normal! zx")
expect("fold levels", { vim.fn.foldlevel(1), vim.fn.foldlevel(3), vim.fn.foldlevel(4), vim.fn.foldclosed(2) }, { 1, 1, 1, -1 })
vim.cmd("1foldclose")
expect("a section folds to its header", { vim.fn.foldclosed(2), vim.fn.foldclosedend(2) }, { 1, 3 })

-- A line that never finishes: one prompt; "Ignore" comments it out and the rest calculates.
local prompts, answer = {}, nil
local real_select = vim.ui.select
vim.ui.select = function(items, opts, on_choice)
  table.insert(prompts, opts.prompt)
  answer = function(i)
    on_choice(items[i], i)
  end
end
require("numara").setup({ offline = true, settings = { calcTimeout = "1" } })
local slow = tmp .. "/Slow.numara"
vim.fn.writefile({ "1 + 1", "spin()", "2 + 2" }, slow)
vim.cmd("edit " .. slow)
local sbuf = vim.api.nvim_get_current_buf()
vim.wait(8000, function()
  return #prompts > 0
end, 20)
vim.wait(1500) -- the dialog stays one while it is open
expect("one timeout prompt", prompts, { "numara: calculating line 2 is taking too long" })
answer(2)
vim.wait(8000, function()
  return marks(sbuf)[3] == "4"
end, 20)
expect("ignored line is commented out", vim.api.nvim_buf_get_lines(sbuf, 1, 2, false)[1], "// spin()")
expect("the rest calculates", { marks(sbuf)[1], marks(sbuf)[3] }, { "2", "4" })
vim.ui.select = real_select
require("numara").setup({ offline = true })
vim.cmd("bwipeout! " .. sbuf)
vim.cmd("buffer " .. nbuf)

-- Sandbox: the server runs under Node's permission model (where this Node has one).
local server = require("numara.server")
local denied = "Access to this API" -- Node: "Access to this API has been restricted"
vim.api.nvim_buf_set_lines(nbuf, 0, 0, false, { "shell()", "peek()" })
vim.wait(8000, function()
  return marks(nbuf)[1] ~= nil and marks(nbuf)[2] ~= nil
end, 20)
if server.permission_flag(require("numara").config.node) then
  expect("sandbox: permission model on", server.sandbox and server.sandbox.permissions ~= false, true)
  -- offline = true here: Node 25+ then gets no network at all (older ones can't close it).
  local major = server.node_version(require("numara").config.node)[1]
  expect("sandbox: network only for exchange rates", server.sandbox and server.sandbox.network, major < 25)
  expect("sandbox: no child processes", (marks(nbuf)[1] or ""):find(denied, 1, true) ~= nil, true)
  expect("sandbox: no reading outside its folders", (marks(nbuf)[2] or ""):find(denied, 1, true) ~= nil, true)
else
  print("skip sandbox: this Node has no permission model")
end
vim.api.nvim_buf_set_lines(nbuf, 0, 2, false, { 'nerdamer.diff("x^3", "x")', 'nerdamer("1").buildFunction()' })
vim.wait(8000, function()
  return marks(nbuf)[1] == "3*x^2"
end, 20)
expect("nerdamer maths still works", marks(nbuf)[1], "3*x^2")
expect("nerdamer.buildFunction is refused", (marks(nbuf)[2] or ""):find("3") == nil and marks(nbuf)[2] ~= nil, true)

vim.api.nvim_buf_set_lines(nbuf, 0, 2, false, {})

vim.cmd("Numara detach")
expect("detach clears", next(marks(nbuf)), nil)
expect("detach restores folding", vim.wo.foldexpr, vim.go.foldexpr)

print(failures == 0 and "all passed" or (failures .. " failed"))
vim.cmd(failures == 0 and "qa!" or "cq!")
