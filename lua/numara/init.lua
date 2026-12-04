-- numara.nvim: Numara's answer column in Neovim, for whole buffers of a filetype and for
-- ```numara blocks in Markdown. Calculation runs in Node using Numara's own engine.
local server = require("numara.server")
local blocks = require("numara.blocks")
local colors = require("numara.colors")
local folding = require("numara.folding")
local userdefs = require("numara.userdefs")

local M = {}

local defaults = {
  filetypes = { "numara" }, -- the whole buffer is a Numara page
  fenced = { "markdown" }, -- only ```numara blocks are calculated
  languages = { "numara", "calc" }, -- fence languages that are Numara blocks
  column = "right", -- "right": one shared column at the right edge | "block": right of each block
  max_width = 0.4, -- widest the right column gets: columns, or a fraction of the window
  separator = "│ ",
  errors = true, -- show error text in the answer column
  debounce = 60, -- ms after the last edit
  node = "node",
  offline = false, -- skip fetching exchange rates
  sandbox = true, -- confine the Node server (see :checkhealth numara); false turns it off
  settings = {}, -- Numara settings, e.g. { precision = "4", notation = "fixed" }
  omnifunc = true, -- set 'omnifunc' (<C-x><C-o>) in attached buffers that have none
  -- Override highlight groups: a group to link to, or a definition, e.g.
  -- { NumaraUnit = "String", NumaraAnswer = { fg = "#1eb5f0", bold = true } }
  highlights = {},
  fold = true, -- fold `# Heading` sections like Numara, in whole-buffer pages
  tips = true, -- K shows Numara's keyword tip in whole-buffer pages (:Numara tip anywhere)
}

M.config = vim.deepcopy(defaults)
local ns = vim.api.nvim_create_namespace("numara")
local state = {} -- buf → { mode, timer, answers, blocks, tick }

-- Building what the engine sees ------------------------------------------------------

--- One engine line per buffer row: block rows keep their text, everything else is "".
--- Keeping the buffer's shape means answer i is row i and lineN matches the line number.
local function engine_lines(buf, s)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  if s.mode == "full" then
    s.blocks = { { first = 0, last = #lines - 1 } }
    return lines
  end
  s.blocks = blocks.find(buf, lines)
  local out = {}
  for i = 1, #lines do
    out[i] = ""
  end
  for _, b in ipairs(s.blocks) do
    for row = b.first, b.last do
      out[row + 1] = lines[row + 1]
    end
  end
  return out
end

local function page_name(buf)
  local name = vim.api.nvim_buf_get_name(buf)
  return name == "" and ("buffer " .. buf) or vim.fn.fnamemodify(name, ":t:r")
end
M.page_name = page_name

--- Every other attached buffer as a page: { name, lines }.
function M.pages(buf)
  local pages = {}
  for other, os in pairs(state) do
    if other ~= buf and vim.api.nvim_buf_is_valid(other) then
      table.insert(pages, { name = page_name(other), lines = engine_lines(other, os) })
    end
  end
  return pages
end

-- Rendering ------------------------------------------------------------------------

local function answer_chunks(a)
  if a.kind == "answer" then
    return { { M.config.separator, "NumaraSeparator" }, { (a.text:gsub("\n", " ")), "NumaraAnswer" } }
  elseif a.kind == "plot" then
    return { { M.config.separator, "NumaraSeparator" }, { "ƒ", "NumaraPlot" } }
  elseif a.kind == "error" and M.config.errors and a.error and a.error ~= "" then
    return { { M.config.separator, "NumaraSeparator" }, { (a.error:gsub("\n", " ")), "NumaraError" } }
  end
end

local function truncate(text, width)
  if vim.fn.strdisplaywidth(text) <= width then
    return text
  end
  local out = vim.fn.strcharpart(text, 0, math.max(width - 1, 0))
  while #out > 0 and vim.fn.strdisplaywidth(out) > width - 1 do
    out = vim.fn.strcharpart(out, 0, vim.fn.strchars(out) - 1)
  end
  return out .. "…"
end

--- Where each visible answer goes in a window: { [row] = { col = n|nil, chunks } }, where col
--- is a window text column (nil = right after the text, used when a line reaches the column).
---
--- "right": one column shared by every visible line, placed so the widest visible answer just
--- fits at the right edge; it widens and narrows as the answers or the view change.
--- "block": just right of each block's widest line.
local function layout(win, buf, s, top, bot)
  local frame = {}
  if not s.answers or not next(s.answers) then
    return frame
  end
  local info = vim.fn.getwininfo(win)[1]
  local textw = info.width - info.textoff
  local leftcol = vim.api.nvim_win_call(win, vim.fn.winsaveview).leftcol
  local sepw = vim.fn.strdisplaywidth(M.config.separator)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local width_of = function(row)
    return vim.fn.strdisplaywidth(lines[row + 1] or "")
  end

  local visible, widest = {}, 0
  for _, b in ipairs(s.blocks or {}) do
    for row = math.max(b.first, top), math.min(b.last, bot) do
      local a = s.answers[row + 1]
      local chunks = a and answer_chunks(a)
      if chunks then
        visible[row] = { chunks = chunks, block = b }
        widest = math.max(widest, vim.fn.strdisplaywidth(chunks[2][1]))
      end
    end
  end

  local max_width = M.config.max_width
  if max_width < 1 then
    max_width = math.floor(textw * max_width)
  end
  local shared = textw - math.max(math.min(widest, max_width), 1) - sepw

  local block_cols = {}
  for row, v in pairs(visible) do
    local col = shared
    if M.config.column == "block" then
      if not block_cols[v.block] then
        local w = 0
        for r = v.block.first, v.block.last do
          w = math.max(w, width_of(r))
        end
        block_cols[v.block] = w + 2 - leftcol
      end
      col = block_cols[v.block]
    end
    local cell = { chunks = { v.chunks[1], { v.chunks[2][1], v.chunks[2][2] } } }
    if col >= 0 and col > width_of(row) - leftcol then
      cell.col = col
      cell.chunks[2][1] = truncate(cell.chunks[2][1], textw - col - sepw)
    end
    frame[row] = cell
  end
  return frame
end

--- Server tokens (UTF-16 columns) for one line → highlight spans in bytes.
local function spans_for(text, tokens)
  local spans = {}
  for _, t in ipairs(tokens) do
    local group = colors.style_group[t[3]]
    if group then
      table.insert(spans, { vim.str_byteindex(text, "utf-16", t[1]), vim.str_byteindex(text, "utf-16", t[2]), group })
    end
  end
  return spans
end

local frames = {} -- win → layout being drawn

-- Drawn per window at redraw time, so every window gets its own column for what it shows,
-- and scrolling or resizing re-lays it out with no autocmds.
vim.api.nvim_set_decoration_provider(ns, {
  on_win = function(_, win, buf, top, bot)
    local s = state[buf]
    if not s then
      frames[win] = nil
      return false
    end
    frames[win] = layout(win, buf, s, top, bot)
    return next(frames[win]) ~= nil or next(s.hl or {}) ~= nil
  end,
  on_line = function(_, win, buf, row)
    -- Numara's syntax colours, while the line still reads as it did when it was tokenized.
    local hl = state[buf] and state[buf].hl and state[buf].hl[row]
    if hl and vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] == hl.text then
      for _, span in ipairs(hl.spans) do
        vim.api.nvim_buf_set_extmark(buf, ns, row, span[1], {
          end_col = span[2],
          hl_group = span[3],
          priority = 110, -- above tree-sitter's markdown code block colours
          ephemeral = true,
        })
      end
    end
    local cell = frames[win] and frames[win][row]
    if not cell then
      return
    end
    local opts = { virt_text = cell.chunks, hl_mode = "combine", priority = 100, ephemeral = true }
    if cell.col then
      opts.virt_text_win_col = cell.col
    else
      opts.virt_text_pos = "eol"
    end
    vim.api.nvim_buf_set_extmark(buf, ns, row, 0, opts)
  end,
})

local function render(buf)
  if not pcall(vim.api.nvim__redraw, { buf = buf, valid = false }) then
    vim.cmd.redraw({ bang = true })
  end
end

-- Scheduling -------------------------------------------------------------------------

local function request(buf)
  local s = state[buf]
  if not s or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  if not server.start(M.config) then
    return
  end
  local lines = engine_lines(buf, s)
  if #s.blocks == 0 then
    s.answers = {}
    render(buf)
    return
  end
  s.uses_pages = table.concat(lines, "\n"):find("page%s*%(") ~= nil
  local pages = s.uses_pages and M.pages(buf) or {}
  s.tick = vim.api.nvim_buf_get_changedtick(buf)
  server.send({
    type = "calculate",
    buf = buf,
    tick = s.tick,
    name = page_name(buf),
    lines = lines,
    pages = pages,
  })
end

--- Colour edited rows right away from the last calculation's scope, instead of waiting for
--- the next result: Numara's mode is cheap, the calculation may not be.
local function highlight_dirty(buf)
  local s = state[buf]
  if not s or not s.dirty or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local first, last = s.dirty[1], s.dirty[2]
  s.dirty = nil
  if not server.start(M.config) then
    return
  end
  local all = engine_lines(buf, s) -- also refreshes s.blocks
  last = math.min(last, #all - 1)
  if last < first then
    return
  end
  local rows = {}
  for row = first, last do
    table.insert(rows, all[row + 1])
  end
  server.request({ type = "highlight", buf = buf, lines = rows }, function(msg)
    if not msg or not state[buf] or not vim.api.nvim_buf_is_valid(buf) then
      return
    end
    local now = vim.api.nvim_buf_get_lines(buf, first, last + 1, false)
    for i, tokens in ipairs(msg.tokens or {}) do
      local row, text = first + i - 1, now[i]
      if text == rows[i] then -- in a block, and unchanged since asked
        s.hl[row] = #tokens > 0 and { text = text, spans = spans_for(text, tokens) } or nil
      end
    end
    render(buf)
  end)
end

--- Keep answers and colours on their lines when lines are added or removed above them, so
--- nothing jumps while the recalculation runs. Rows first..last_old were replaced by
--- first..last_new (0-based, end exclusive).
local function shift(s, first, last_old, last_new)
  local delta = last_new - last_old
  local hl = {}
  for row, v in pairs(s.hl or {}) do
    if row < first then
      hl[row] = v
    elseif row >= last_old then
      hl[row + delta] = v
    end
  end
  s.hl = hl
  if delta ~= 0 and s.answers then
    local answers, n = {}, 0
    for i in pairs(s.answers) do
      n = math.max(n, i)
    end
    for i = 1, n do
      local row = i - 1
      if row < math.min(last_old, last_new) then -- above the edit, or an edited row
        answers[i] = s.answers[i]
      elseif row >= last_old then
        answers[i + delta] = s.answers[i]
      end
    end
    s.answers = answers
  end
end

local function schedule(buf)
  local s = state[buf]
  if not s then
    return
  end
  s.timer:stop()
  s.timer:start(M.config.debounce, 0, vim.schedule_wrap(function()
    request(buf)
    -- Pages that read this one through page("…") need recalculating too.
    for other, os in pairs(state) do
      if other ~= buf and os.uses_pages then
        request(other)
      end
    end
  end))
end

server.on("result", function(msg)
  timed_out = nil
  local s = state[msg.buf]
  if not s or not vim.api.nvim_buf_is_valid(msg.buf) then
    return
  end
  if msg.tick ~= vim.api.nvim_buf_get_changedtick(msg.buf) then
    -- Stale. Usually a newer request is already scheduled, but the tick also moves without
    -- on_lines (e.g. while :edit finishes loading), so make sure one is.
    return schedule(msg.buf)
  end
  s.answers = msg.answers
  s.hl = {}
  local lines = vim.api.nvim_buf_get_lines(msg.buf, 0, -1, false)
  for i, tokens in ipairs(msg.tokens or {}) do
    if lines[i] and #tokens > 0 then
      s.hl[i - 1] = { text = lines[i], spans = spans_for(lines[i], tokens) }
    end
  end
  render(msg.buf)
end)

-- Numara's timeout dialog: one at a time, and it no longer applies once the calculation has
-- finished (Numara closes it then; a prompt here can't be closed, so its answer is dropped).
local timeout_open, timed_out = false, nil
server.on("timeout", function(msg)
  timed_out = msg
  if timeout_open then
    return
  end
  timeout_open = true
  local buf, row = msg.buf, msg.line
  local prompt = row and row >= 0 and ("numara: calculating line %d is taking too long"):format(row + 1)
    or "numara: calculations are taking too long"
  vim.ui.select({ "Wait", "Ignore line (comment it out)" }, { prompt = prompt }, function(_, idx)
    timeout_open = false
    if timed_out ~= msg then
      return -- finished meanwhile, or a newer timeout replaced this one
    end
    timed_out = nil
    if idx == 2 then
      server.send({ type = "cancel" })
      if buf and row and row >= 0 and vim.api.nvim_buf_is_valid(buf) then
        local text = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1]
        local trimmed = vim.trim(text or "")
        if text and not vim.startswith(trimmed, "//") and not vim.startswith(trimmed, "#") then
          vim.api.nvim_buf_set_text(buf, row, 0, row, 0, { "// " })
        end
      else
        vim.notify("numara: calculations took too long and were cancelled", vim.log.levels.WARN)
      end
    else
      server.send({ type = "wait" })
    end
  end)
end)

local announce_rates = false -- set by :Numara rates
server.on("rates", function(msg)
  if announce_rates then
    announce_rates = false
    vim.notify("numara: exchange rates from " .. tostring(msg.date), vim.log.levels.INFO)
  end
  for buf in pairs(state) do
    request(buf)
  end
end)

server.on("userdefs", function(msg)
  userdefs.update(msg.files)
end)

server.on("error", function(msg)
  vim.notify("numara: " .. tostring(msg.message), vim.log.levels.WARN)
end)

-- Public API -------------------------------------------------------------------------

---@param mode? "full"|"fenced" defaults from the filetype
function M.attach(buf, mode)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  if state[buf] then
    return
  end
  if not mode then
    mode = vim.tbl_contains(M.config.fenced, vim.bo[buf].filetype) and "fenced" or "full"
  end
  state[buf] = { mode = mode, timer = vim.uv.new_timer(), answers = {}, blocks = {}, hl = {} }
  if mode == "full" then
    if M.config.fold then
      for _, win in ipairs(vim.fn.win_findbuf(buf)) do
        folding.enable(win)
      end
      state[buf].fold_au = vim.api.nvim_create_autocmd("BufWinEnter", {
        buffer = buf,
        callback = function()
          folding.enable(vim.api.nvim_get_current_win())
        end,
      })
    end
    if M.config.tips and vim.fn.maparg("K", "n", false, true).buffer ~= 1 then
      vim.keymap.set("n", "K", require("numara.tips").show, { buffer = buf, desc = "Numara keyword tip" })
      state[buf].set_k = true
    end
  end
  if M.config.omnifunc and vim.bo[buf].omnifunc == "" then
    vim.bo[buf].omnifunc = "v:lua.require'numara.complete'.omnifunc"
    state[buf].set_omnifunc = true
  end
  vim.api.nvim_buf_attach(buf, false, {
    on_lines = function(_, _, _, first, last_old, last_new)
      local s = state[buf]
      if not s then
        return true -- detach
      end
      shift(s, first, last_old, last_new)
      local d = s.dirty
      s.dirty = { d and math.min(d[1], first) or first, math.max(d and (d[2] + last_new - last_old) or 0, last_new - 1, first) }
      if not d then
        vim.schedule(function()
          highlight_dirty(buf)
        end)
      end
      schedule(buf)
    end,
    on_reload = function()
      schedule(buf)
    end,
    on_detach = function()
      M.detach(buf)
    end,
  })
  request(buf)
end

function M.detach(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  local s = state[buf]
  if not s then
    return
  end
  s.timer:stop()
  s.timer:close()
  state[buf] = nil
  server.send({ type = "forget", buf = buf })
  folding.forget(buf)
  if s.fold_au then
    pcall(vim.api.nvim_del_autocmd, s.fold_au)
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      folding.disable(win)
    end
  end
  if s.set_k and vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.keymap.del, "n", "K", { buffer = buf })
  end
  if s.set_omnifunc and vim.api.nvim_buf_is_valid(buf) then
    vim.bo[buf].omnifunc = ""
  end
  if vim.api.nvim_buf_is_valid(buf) then
    render(buf)
  end
end

function M.attached(buf)
  return state[(buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf] ~= nil
end

--- Whether a row (0-based) is calculated: inside the page or a ```numara block.
function M.in_page(buf, row)
  local s = state[(buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf]
  if not s then
    return false
  end
  if s.mode == "full" then
    return true
  end
  for _, b in ipairs(s.blocks or {}) do
    if row >= b.first and row <= b.last then
      return true
    end
  end
  return false
end

--- Highlight spans for a row (1-based): { {start_byte, end_byte, group} }.
function M.highlights(buf, row)
  local s = state[(buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf]
  local hl = s and s.hl and s.hl[row - 1]
  return hl and hl.spans or {}
end

--- What Numara copies for a row's answer (1-based, defaults to the cursor line): its copy
--- value, which follows the copyThouSep setting; for a plot, the function.
function M.answer(buf, row)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  local s = state[buf]
  row = row or vim.api.nvim_win_get_cursor(0)[1]
  local a = s and s.answers[row]
  if a and (a.kind == "answer" or a.kind == "plot") then
    return a.copy or a.text
  end
end

--- The answer column as drawn in a window: { [row] = { col = n|nil, text } } (rows 1-based).
function M.layout(win)
  win = (win == nil or win == 0) and vim.api.nvim_get_current_win() or win
  local buf = vim.api.nvim_win_get_buf(win)
  local s = state[buf]
  if not s then
    return {}
  end
  local top = vim.fn.line("w0", win) - 1
  local bot = vim.fn.line("w$", win) - 1
  local out = {}
  for row, cell in pairs(layout(win, buf, s, top, bot)) do
    out[row + 1] = { col = cell.col, text = cell.chunks[2][1] }
  end
  return out
end

function M.recalculate()
  for buf in pairs(state) do
    request(buf)
  end
end

--- Re-read functions.json and units.json, then recalculate.
function M.reload()
  server.send({ type = "reload" })
  M.recalculate()
end

function M.restart()
  server.stop()
  vim.defer_fn(M.recalculate, 50)
end

local function command(opts)
  local sub = opts.fargs[1] or "toggle"
  if sub == "attach" then
    M.attach(0, opts.fargs[2])
  elseif sub == "detach" then
    M.detach(0)
  elseif sub == "toggle" then
    if M.attached(0) then
      M.detach(0)
    else
      M.attach(0, opts.fargs[2])
    end
  elseif sub == "yank" then
    local text = M.answer(0)
    if not text then
      return vim.notify("numara: no answer on this line", vim.log.levels.WARN)
    end
    vim.fn.setreg(vim.v.register, text)
    vim.notify("numara: yanked " .. text)
  elseif sub == "reload" then
    M.reload()
  elseif sub == "restart" then
    M.restart()
  elseif sub == "tip" then
    require("numara.tips").show()
  elseif sub == "rates" then
    if server.start(M.config) then
      announce_rates = true
      server.send({ type = "rates" })
    end
  else
    vim.notify("numara: unknown subcommand " .. sub, vim.log.levels.ERROR)
  end
end

function M.setup(opts)
  M.config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
  if server.running() then
    server.send({ type = "settings", settings = next(M.config.settings) and M.config.settings or vim.empty_dict() })
  end

  colors.apply(M.config.highlights)

  vim.api.nvim_create_user_command("Numara", command, {
    nargs = "*",
    complete = function(_, line)
      if line:match("^%S+%s+%S*$") then
        return { "toggle", "attach", "detach", "yank", "tip", "reload", "restart", "rates" }
      end
      return { "full", "fenced" }
    end,
    desc = "Numara answer column",
  })

  local group = vim.api.nvim_create_augroup("numara", { clear = true })
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = group,
    callback = function()
      colors.apply(M.config.highlights)
    end,
  })
  local function auto(buf)
    local ft = vim.bo[buf].filetype
    if vim.tbl_contains(M.config.filetypes, ft) then
      M.attach(buf, "full")
    elseif vim.tbl_contains(M.config.fenced, ft) then
      M.attach(buf, "fenced")
    end
  end
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    callback = function(ev)
      M.detach(ev.buf)
      auto(ev.buf)
    end,
  })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    pattern = { server.config_dir() .. "/functions.json", server.config_dir() .. "/units.json" },
    callback = M.reload,
  })
  vim.api.nvim_create_autocmd("BufReadPost", {
    group = group,
    pattern = { server.config_dir() .. "/functions.json", server.config_dir() .. "/units.json" },
    callback = function(ev)
      userdefs.apply(ev.buf)
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", { group = group, callback = server.stop })

  -- Buffers that were already open when setup() ran.
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and not state[buf] then
      auto(buf)
    end
  end
end

return M
