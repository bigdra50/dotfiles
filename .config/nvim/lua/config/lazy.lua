local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not (vim.uv or vim.loop).fs_stat(lazypath) then
  local lazyrepo = "https://github.com/folke/lazy.nvim.git"
  local out = vim.fn.system({ "git", "clone", "--filter=blob:none", "--branch=stable", lazyrepo, lazypath })
  if vim.v.shell_error ~= 0 then
    vim.api.nvim_echo({
      { "Failed to clone lazy.nvim:\n", "ErrorMsg" },
      { out, "WarningMsg" },
      { "\nPress any key to exit..." },
    }, true, {})
    vim.fn.getchar()
    os.exit(1)
  end
end
vim.opt.rtp:prepend(lazypath)

-- Load plugins
local plugins = {}

-- Load all plugin modules
local plugin_modules = {
  require("plugins.ui"),
  require("plugins.lsp"),
  require("plugins.editor"),
  require("plugins.ai"),
  require("config.lang").all().plugins,
}

for _, module in ipairs(plugin_modules) do
  for _, plugin in ipairs(module) do
    table.insert(plugins, plugin)
  end
end

require("lazy").setup(plugins, {
  -- luarocks が要るプラグインが無い。有効のままだと Lua 5.1 を探して checkhealth が警告する
  rocks = { enabled = false },
  ui = { border = "rounded" },
  checker = {
    enabled = true,
    frequency = 3600, -- 1時間ごとにチェック
    notify = true,
  },
  performance = {
    rtp = {
      disabled_plugins = {
        "gzip",
        "matchit",
        "matchparen",
        "netrwPlugin",
        "tarPlugin",
        "tohtml",
        "tutor",
        "zipPlugin",
      },
    },
  },
})

-- 起動直後の操作に近い順
require("config.warmup").setup({
  "gitsigns.nvim",
  "fidget.nvim",
  "blink.cmp",
  "conform.nvim",
  "oil.nvim",
})
