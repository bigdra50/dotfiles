---@type Lang
return {
  plugins = {
    {
      "iamcco/markdown-preview.nvim",
      cmd = { "MarkdownPreview", "MarkdownPreviewStop" },
      ft = "markdown",
      build = "cd app && npm install",
      init = function()
        vim.g.mkdp_filetypes = { "markdown" }
      end,
    },
  },
  servers = {
    marksman = { ft = { "markdown" }, exe = "marksman" },
  },
  tools = { "marksman", "prettier" },
  formatters = { markdown = require("config.format").prettier },
  save = { markdown = require("config.format").PRETTIER_FILES },
}
