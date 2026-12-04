-- blink.cmp source:
--   sources = { providers = { numara = { name = "Numara", module = "numara.blink" } } }
-- and add "numara" to the sources of the filetypes you use it in (numara, markdown).
local complete = require("numara.complete")

local Kind = vim.lsp.protocol.CompletionItemKind
local kinds = {
  ["function"] = Kind.Function,
  udf = Kind.Function,
  excel = Kind.Function,
  constant = Kind.Constant,
  unit = Kind.Unit,
  udu = Kind.Unit,
  datetime = Kind.Method,
  keyword = Kind.Keyword,
  variable = Kind.Variable,
  line = Kind.Reference,
  currency = Kind.Value,
  page = Kind.Module,
}

local LIMIT = 100 -- per request, in Numara's order; more than a menu shows

local source = {}

function source.new()
  return setmetatable({}, { __index = source })
end

function source:enabled()
  return require("numara").attached(0)
end

-- "." starts DateTime./formulajs./object members, a quote starts page("…") names.
function source:get_trigger_characters()
  return { ".", '"', "'", "`" }
end

function source:get_completions(ctx, callback)
  local row = ctx.cursor[1] - 1
  return complete.request(ctx.bufnr, row, ctx.cursor[2], function(result)
    local items = {}
    for _, item in ipairs(result and result.list or {}) do
      local text = item.text
      table.insert(items, {
        label = text,
        -- blink matches against its own keyword, which stops at dots ("DateTime.fr" → "fr").
        filterText = text:match("[^.]*$"),
        kind = kinds[item.kind] or Kind.Text,
        labelDetails = item.desc and { description = item.desc } or nil,
        detail = item.desc,
        textEdit = {
          newText = text,
          range = {
            start = { line = row, character = result.from },
            ["end"] = { line = row, character = result.to },
          },
        },
      })
    end
    -- Numara matches by prefix; blink's own filtering is fuzzy ("mi" would keep "magic"), so
    -- ask again as the word changes. LIMIT keeps each answer small for short prefixes.
    callback({ items = items, is_incomplete_forward = true, is_incomplete_backward = true })
  end, LIMIT)
end

return source
