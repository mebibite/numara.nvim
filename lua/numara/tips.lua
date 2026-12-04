-- Keyword tips at the cursor: what Numara shows on hover (server/tips.js), in a float.
local server = require("numara.server")

local M = {}

--- Calls cb(tip) with { text, code?, from, to } (UTF-16 columns) or nil.
function M.request(buf, row, col, cb)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  local numara = require("numara")
  if not numara.attached(buf) or not numara.in_page(buf, row) or not server.start(numara.config) then
    return cb(nil)
  end
  local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
  server.request({ type = "tip", buf = buf, line = line, ch = vim.str_utfindex(line, "utf-16", col) }, function(msg)
    cb(msg and msg.tip or nil)
  end)
end

function M.show()
  local cur = vim.api.nvim_win_get_cursor(0)
  M.request(0, cur[1] - 1, cur[2], function(tip)
    if not tip then
      return vim.notify("numara: nothing to explain here", vim.log.levels.INFO)
    end
    local lines = vim.split(tip.text, "\n", { plain = true })
    if tip.code and #tip.code > 0 then
      table.insert(lines, "")
      for _, c in ipairs(tip.code) do
        table.insert(lines, "`" .. c .. "`")
      end
    end
    vim.lsp.util.open_floating_preview(lines, "markdown", { focus_id = "numara-tip", border = "rounded" })
  end)
end

return M
