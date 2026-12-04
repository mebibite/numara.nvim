-- Autocomplete, computed by the server with a port of Numara's own hint helper
-- (server/hints.js): which word is being completed, the candidates, and their order.
-- Used by the blink.cmp source in numara/blink.lua and by 'omnifunc'.
local server = require("numara.server")

local M = {}

--- Candidates at (row, col): 0-based row, byte col. Calls cb(result) with
--- { list = { {text, kind, desc} }, from, to, incomplete } where from/to are UTF-16 columns (as
--- LSP and CodeMirror count), or cb(nil) outside a Numara page. `limit` caps the list, in
--- Numara's order; `incomplete` then says it was cut. Returns a cancel function.
function M.request(buf, row, col, cb, limit)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  local numara = require("numara")
  if not numara.attached(buf) or not numara.in_page(buf, row) or not server.start(numara.config) then
    cb(nil)
    return function() end
  end
  local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
  local before = line:sub(1, col)
  local id = server.request({
    type = "complete",
    buf = buf,
    name = numara.page_name(buf),
    line = line,
    ch = vim.str_utfindex(line, "utf-16", col),
    row = row,
    limit = limit,
    -- Other pages are only read for page("…") names and their variables after a dot.
    pages = (before:find("page", 1, true) or before:find(".", 1, true)) and numara.pages(buf) or {},
  }, function(msg)
    cb(msg and { list = msg.list or {}, from = msg.from, to = msg.to, incomplete = msg.incomplete == true } or nil)
  end)
  return function()
    if id then
      server.cancel_request(id)
    end
  end
end

local function wait(buf, row, col)
  local result, done = nil, false
  M.request(buf, row, col, function(r)
    result, done = r, true
  end)
  vim.wait(1000, function()
    return done
  end, 5)
  return result
end

local omni -- result of the findstart call, reused for the matches call
function M.omnifunc(findstart, _)
  if findstart == 1 then
    local buf = vim.api.nvim_get_current_buf()
    local cur = vim.api.nvim_win_get_cursor(0)
    omni = wait(buf, cur[1] - 1, cur[2])
    if not omni then
      return -3
    end
    return vim.str_byteindex(vim.api.nvim_get_current_line(), "utf-16", omni.from)
  end
  local out = {}
  for _, item in ipairs(omni and omni.list or {}) do
    table.insert(out, { word = item.text, kind = item.kind, menu = item.desc, icase = 1, dup = 1 })
  end
  return out
end

return M
