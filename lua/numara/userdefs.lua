-- Problems in functions.json / units.json, shown as diagnostics in those files (and once as a
-- notification, since the files are usually not open when the problem appears).
local M = {}

local ns = vim.api.nvim_create_namespace("numara.userdefs")
local problems = {} -- absolute file → { {line, message} }

local function apply(buf)
  local file = vim.fs.normalize(vim.api.nvim_buf_get_name(buf))
  local list = problems[file]
  if not list then
    return
  end
  local diags = {}
  for _, p in ipairs(list) do
    table.insert(diags, {
      lnum = p.line or 0,
      col = 0,
      severity = vim.diagnostic.severity.ERROR,
      source = "numara",
      message = p.message,
    })
  end
  vim.diagnostic.set(ns, buf, diags)
end

--- From the server's {type:'userdefs', files} message.
function M.update(files)
  local lines = {}
  problems = {}
  for _, f in ipairs(files or {}) do
    local file = vim.fs.normalize(f.file)
    problems[file] = f.problems or {}
    if #problems[file] > 0 then
      table.insert(lines, ("%s: %d problem%s"):format(vim.fn.fnamemodify(file, ":t"), #problems[file], #problems[file] == 1 and "" or "s"))
    end
  end
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then
      apply(buf)
    end
  end
  if #lines > 0 then
    vim.notify("numara: " .. table.concat(lines, ", ") .. " (those definitions are skipped)", vim.log.levels.WARN)
  end
end

--- For a buffer that was just opened.
M.apply = apply

--- Diagnostics in buf (for tests): { {lnum, message} }.
function M.get(buf)
  return vim.tbl_map(function(d)
    return { d.lnum, d.message }
  end, vim.diagnostic.get(buf, { namespace = ns }))
end

return M
