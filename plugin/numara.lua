if vim.g.loaded_numara then
  return
end
vim.g.loaded_numara = true
-- Works without configuration; calling require("numara").setup(opts) again overrides this.
require("numara").setup()
