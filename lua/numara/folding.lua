-- Section folding: a port of Numara's fold rangefinder (src/js/editor/folding.js). A header
-- (`# Title` … `###### Title`, also behind `//`) folds everything up to the next header of the
-- same or a higher level, or an end-of-section line (`#` alone, or `#!`), minus trailing blank
-- lines. Used in whole-buffer pages; Markdown keeps its own folding.
local M = {}

-- Lua patterns for HEADER_REGEXP /^\s*(?:\/\/\s*)?(#{1,6})\s+(\S.*)$/ and
-- END_SECTION_REGEXP /^\s*(?:\/\/\s*)?#[!\s]*$/.
local function header_level(text)
  local rest = text:match("^%s*//%s*(.*)$") or text:match("^%s*(.*)$")
  local hashes, title = rest:match("^(#+)%s+(%S.*)$")
  if hashes and #hashes <= 6 and title then
    return #hashes
  end
end

local function is_end(text)
  local rest = text:match("^%s*//%s*(.*)$") or text:match("^%s*(.*)$")
  return rest:match("^#[!%s]*$") ~= nil
end

--- Numara's ranges for a list of lines: { {first, last} } (1-based, header row first).
function M.ranges(lines)
  local out = {}
  local last_line = #lines
  for start, text in ipairs(lines) do
    local level = not is_end(text) and header_level(text)
    if level then
      local end_line = -1
      for i = start + 1, last_line do
        if is_end(lines[i]) then
          end_line = i
          break
        end
        local next_level = header_level(lines[i])
        if next_level and next_level <= level then
          end_line = i - 1
          break
        end
      end
      if end_line == -1 then
        end_line = last_line
      end
      while end_line > start and vim.trim(lines[end_line]) == "" do
        end_line = end_line - 1
      end
      if end_line > start then
        table.insert(out, { start, end_line })
      end
    end
  end
  return out
end

local cache = {} -- buf → { tick, levels }

--- 'foldexpr' values for every line: ">N" where a fold starts, else its depth.
local function levels(buf)
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local c = cache[buf]
  if c and c.tick == tick then
    return c.levels
  end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local depth, starts = {}, {}
  for i = 1, #lines do
    depth[i] = 0
  end
  for _, r in ipairs(M.ranges(lines)) do
    starts[r[1]] = true
    for i = r[1], r[2] do
      depth[i] = depth[i] + 1
    end
  end
  local out = {}
  for i = 1, #lines do
    out[i] = starts[i] and (">" .. depth[i]) or tostring(depth[i])
  end
  cache[buf] = { tick = tick, levels = out }
  return out
end

function M.foldexpr()
  return levels(vim.api.nvim_get_current_buf())[vim.v.lnum] or "0"
end

local EXPR = "v:lua.require'numara.folding'.foldexpr()"

--- Use Numara's folds in a window showing buf. Like Numara, nothing starts folded.
function M.enable(win)
  local wo = vim.wo[win][0]
  if wo.foldexpr == EXPR then
    return
  end
  wo.foldmethod = "expr"
  wo.foldexpr = EXPR
  wo.foldlevel = 99
end

--- Back to the global fold settings, if the window still uses ours.
function M.disable(win)
  local wo = vim.wo[win][0]
  if wo.foldexpr ~= EXPR then
    return
  end
  wo.foldmethod = vim.go.foldmethod
  wo.foldexpr = vim.go.foldexpr
  wo.foldlevel = vim.go.foldlevel
end

function M.forget(buf)
  cache[buf] = nil
end

return M
