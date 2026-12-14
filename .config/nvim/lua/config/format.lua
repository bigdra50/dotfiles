-- 整形の選び方。保存時と <leader>fmt の両方がここを通る
local M = {}

M.BIOME_FILES = { "biome.json", "biome.jsonc", ".biome.json", ".biome.jsonc" }
M.PRETTIER_FILES = {
  ".prettierrc",
  ".prettierrc.json",
  ".prettierrc.yml",
  ".prettierrc.yaml",
  ".prettierrc.json5",
  ".prettierrc.js",
  ".prettierrc.cjs",
  ".prettierrc.mjs",
  ".prettierrc.ts",
  ".prettierrc.toml",
  "prettier.config.js",
  "prettier.config.cjs",
  "prettier.config.mjs",
  "prettier.config.ts",
}

-- 常駐する prettierd は使わない。自動で終了せず、ディレクトリごとに 100 MB 前後のプロセスが残り続ける
M.prettier = { "prettier" }

---@param bufnr integer
---@param names string[]
---@return string? 見つかった設定ファイル
function M.find_up(bufnr, names)
  return vim.fs.find(names, { path = vim.api.nvim_buf_get_name(bufnr), upward = true, type = "file", limit = 1 })[1]
end

--- 保存時に整形してよいか
---@param bufnr integer
---@return boolean
function M.on_save(bufnr)
  local rule = require("config.lang").all().save[vim.bo[bufnr].filetype]
  if type(rule) == "table" then
    return M.find_up(bufnr, rule) ~= nil
  end
  return rule == true
end

--- biome の LSP が使えればそれで整形する。起動済みのプロセスを使うので、CLI を毎回起動するより速い。
--- 使えなければ、biome の設定がある場所では biome、無い場所では prettier を使う
---@param bufnr integer
---@return table conform の FiletypeFormatter
function M.web(bufnr)
  -- 整形の機能は attach の少し後に登録される。登録の前は CLI で整形する
  if #vim.lsp.get_clients({ bufnr = bufnr, name = "biome", method = "textDocument/formatting" }) > 0 then
    return { lsp_format = "prefer", name = "biome" }
  end
  return M.find_up(bufnr, M.BIOME_FILES) and { "biome" } or M.prettier
end

return M
