-- shellcheck は bashls が呼ぶ
---@type Lang
return {
  servers = {
    bashls = { ft = { "bash", "sh" }, exe = { "node", "bash-language-server" } },
  },
  tools = vim.list_extend(
    { "bash-language-server", "shfmt" },
    vim.fn.has("win32") == 1 and { "shellcheck" } or {} -- Windows 以外では mise の版を使う
  ),
  formatters = { sh = { "shfmt" }, bash = { "shfmt" } },
  -- shfmt には専用の設定ファイルが無く、書式を決めているプロジェクトか判定できないので、保存時は整形しない
}
