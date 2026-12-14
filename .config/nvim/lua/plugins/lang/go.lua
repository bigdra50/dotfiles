---@type Lang
return {
  plugins = {
    {
      "ray-x/go.nvim",
      dependencies = {
        "ray-x/guihua.lua",
        "neovim/nvim-lspconfig",
        "nvim-treesitter/nvim-treesitter",
      },
      config = function()
        require("go").setup()

        vim.api.nvim_create_autocmd("FileType", {
          pattern = "go",
          group = vim.api.nvim_create_augroup("GoSettings", { clear = true }),
          callback = function()
            vim.opt_local.tabstop = 4
            vim.opt_local.shiftwidth = 4
            vim.opt_local.expandtab = false
          end,
        })
      end,
      ft = { "go", "gomod" },
      build = ':lua require("go.install").update_all_sync()',
    },
  },
  servers = {
    gopls = {
      ft = { "go", "gomod", "gowork", "gotmpl" },
      exe = { "gopls", "go" }, -- 定義が `go env` を呼ぶ
      config = {
        settings = {
          gopls = {
            analyses = { unusedparams = true, shadow = true },
            staticcheck = true,
            gofumpt = true,
            usePlaceholders = true,
            completeUnimported = true,
            vulncheck = "Imports",
            hints = {
              assignVariableTypes = true,
              compositeLiteralFields = true,
              compositeLiteralTypes = true,
              constantValues = true,
              functionTypeParameters = true,
              parameterNames = true,
              rangeVariableTypes = true,
            },
          },
        },
      },
    },
  },
  tools = { "gopls", "goimports" },
  formatters = { go = { "goimports", "gofmt" } },
  save = { go = true, gomod = true, gowork = true },
}
