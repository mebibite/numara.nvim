-- Highlight groups for Numara's token styles. By default each links to a standard Neovim group,
-- so the colorscheme decides the colours; setup({ highlights = { … } }) overrides any group
-- with a group name to link to, or a highlight definition such as { fg = "#6b9cd3" }.
local M = {}

M.defaults = {
  NumaraAnswer = "Number",
  NumaraPlot = "Function",
  NumaraError = "DiagnosticVirtualTextError",
  NumaraSeparator = "NonText",
  NumaraComment = "Comment",
  NumaraNumber = "Number",
  NumaraOperator = "Operator",
  NumaraText = "", -- strings and unknown words: plain text
  NumaraVariable = "Identifier",
  NumaraKeyword = "Keyword",
  NumaraFunction = "Function",
  NumaraConstant = "Constant",
  NumaraUnit = "Type",
  NumaraCurrency = "Special",
  NumaraExcel = "Function",
}

-- Numara's token styles → groups (the grouping is Numara's, from src/js/ui/theme.js).
M.style_group = {
  comment = "NumaraComment",
  constant = "NumaraConstant",
  currency = "NumaraCurrency",
  excel = "NumaraExcel",
  formulajs = "NumaraFunction",
  ["function"] = "NumaraFunction",
  nerdamer = "NumaraFunction",
  udf = "NumaraFunction",
  datetime = "NumaraFunction",
  keyword = "NumaraKeyword",
  lineNo = "NumaraKeyword",
  number = "NumaraNumber",
  text = "NumaraText",
  operator = "NumaraOperator",
  unit = "NumaraUnit",
  udu = "NumaraUnit",
  variable = "NumaraVariable",
}

local function spec(value)
  if type(value) == "string" then
    return value == "" and {} or { link = value }
  end
  return vim.deepcopy(value)
end

--- Define every group: overrides as given, the rest as `default` links (so a colorscheme that
--- styles a Numara group itself still wins over the link).
---@param overrides? table<string, string|vim.api.keyset.highlight>
function M.apply(overrides)
  overrides = overrides or {}
  for group, link in pairs(M.defaults) do
    local custom = overrides[group]
    if custom ~= nil then
      vim.api.nvim_set_hl(0, group, spec(custom))
    else
      local s = spec(link)
      s.default = true
      vim.api.nvim_set_hl(0, group, s)
    end
  end
end

return M
