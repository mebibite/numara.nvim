-- Finds ```numara (and ```calc, see the `languages` option) fenced blocks. Returns a list of { first = row, last = row } (0-based,
-- content rows only, inclusive). Uses the markdown tree-sitter parser when available so
-- fences inside lists and block quotes are found correctly; otherwise scans lines.
local M = {}

local query

local function is_numara(info)
  -- ```numara, ```{numara} (Quarto), ```numara isolated, …
  local lang = info:match("^%s*{?%s*([%w_%-]+)")
  return lang ~= nil and vim.tbl_contains(require("numara").config.languages, lang)
end

local function from_treesitter(buf)
  local ok, parser = pcall(vim.treesitter.get_parser, buf, "markdown", { error = false })
  if not ok or not parser then
    return nil
  end
  if not query then
    query = vim.treesitter.query.parse(
      "markdown",
      [[(fenced_code_block (info_string) @info (code_fence_content) @body)]]
    )
  end
  local tree = parser:parse()[1]
  local blocks = {}
  for _, match in query:iter_matches(tree:root(), buf, 0, -1) do
    local info, body
    for id, nodes in pairs(match) do
      local node = type(nodes) == "table" and nodes[#nodes] or nodes
      if query.captures[id] == "info" then
        info = node
      else
        body = node
      end
    end
    if info and body and is_numara(vim.treesitter.get_node_text(info, buf)) then
      local sr, _, er, ec = body:range()
      if ec == 0 then
        er = er - 1
      end
      -- In list items the parser can include the indented closing fence in the content.
      local last = vim.api.nvim_buf_get_lines(buf, er, er + 1, false)[1] or ""
      if er >= sr and last:match("^%s*[`~][`~][`~]+%s*$") then
        er = er - 1
      end
      if er >= sr then
        table.insert(blocks, { first = sr, last = er })
      end
    end
  end
  table.sort(blocks, function(a, b)
    return a.first < b.first
  end)
  return blocks
end

--- Line scan fallback for buffers without a markdown parser.
function M.scan(lines)
  local blocks, open, fence, numara = {}, nil, nil, false
  for i, line in ipairs(lines) do
    local row = i - 1
    if not open then
      local f, info = line:match("^%s*(```+)(.*)$")
      if not f then
        f, info = line:match("^%s*(~~~+)(.*)$")
      end
      if f then
        -- Other languages' blocks are tracked too, so a ```numara inside them is ignored.
        open, fence, numara = row, f, is_numara(info)
      end
    else
      local f = line:match("^%s*([`~]+)%s*$")
      if f and f:sub(1, 1) == fence:sub(1, 1) and #f >= #fence then
        if numara and row - 1 >= open + 1 then
          table.insert(blocks, { first = open + 1, last = row - 1 })
        end
        open = nil
      end
    end
  end
  return blocks
end

function M.find(buf, lines)
  local lang = vim.treesitter.language.get_lang(vim.bo[buf].filetype) or ""
  if lang == "markdown" then
    local blocks = from_treesitter(buf)
    if blocks then
      return blocks
    end
  end
  return M.scan(lines)
end

return M
