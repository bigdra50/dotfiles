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
    {
      "jannis-baum/vivify.vim",
      -- ft では読み込まない。プレビューを開いていなくても、カーソルを動かすたびに curl を起動するため
      cmd = "Vivify",
      -- Windows 向けの配布物は無い
      cond = function()
        return vim.fn.executable("viv") == 1
      end,
      config = function()
        -- 同期の autocmd は次の BufEnter で登録される。いま開いているバッファの分をここで登録する
        vim.cmd("doautocmd <nomodeline> vivify_init BufEnter")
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
