-- 言語ごとの設定（lua/plugins/lang/*.lua）を集める。1 言語 1 ファイルで、返す表の形は Lang
--
-- 不変条件
--   * サーバー名と、filetype ごとのフォーマッターとリンターは、1 つのファイルだけが定義する（重複は起動時にエラー）
--   * サーバーの定義は、その filetype を初めて開いたときにだけ読む
local M = {}

---@class LangServer
---@field ft string[] 使う filetype。lspconfig の filetypes はこの値で上書きする
---@field exe? string|string[] PATH に要る実行ファイル。1 つでも無いマシンでは有効にしない。nil は config.root_dir が判定する
---@field config? vim.lsp.Config lspconfig の定義に重ねる設定
---@field keys? fun(bufnr: integer, client: vim.lsp.Client) attach したバッファだけに割り当てるキー

---@class Lang
---@field plugins? table[] lazy.nvim の spec
---@field servers? table<string, LangServer>
---@field tools? string[] Mason で入れるもの
---@field formatters? table<string, table> conform の formatters_by_ft
---@field formatter_config? table<string, conform.FormatterConfigOverride> conform の組み込みの定義を上書きするもの
---@field save? table<string, true|string[]> 保存時に整形する filetype。true は常に、string[] はその設定ファイルが上の階層にあるときだけ
---@field on_type? table<string, true> 入力中にも整形する filetype。save の条件を満たす場所だけで行う
---@field cinoptions? table<string, fun(buf: integer): string> 本体の cindent で字下げする filetype と、その設定。無い filetype は Treesitter で字下げする
---@field postfix? table<string, Postfix> 式の後ろに .if などと打つと展開するひな形。サーバーが自分で返す言語（gopls など）には書かない
---@field linters? table<string, string[]> nvim-lint の linters_by_ft
---@field dap? fun(dap: table) nvim-dap を読み込んだ直後に呼ぶ

M.names = {
  "cpp",
  "cs",
  "data",
  "docker",
  "go",
  "haskell",
  "lua",
  "markdown",
  "openscad",
  "python",
  "rust",
  "shell",
  "swift",
  "unity",
  "web",
}

---@type { plugins: table[], servers: table<string, LangServer>, tools: string[], formatters: table, formatter_config: table, save: table, on_type: table<string, true>, cinoptions: table<string, fun(buf: integer): string>, postfix: table<string, Postfix>, linters: table, dap: (fun(dap: table))[] }
local merged

function M.all()
  if merged then
    return merged
  end
  merged = {
    plugins = {},
    servers = {},
    tools = {},
    formatters = {},
    formatter_config = {},
    save = {},
    on_type = {},
    cinoptions = {},
    postfix = {},
    linters = {},
    dap = {},
  }
  for _, name in ipairs(M.names) do
    local lang = require("plugins.lang." .. name) ---@type Lang
    vim.list_extend(merged.plugins, lang.plugins or {})
    for _, tool in ipairs(lang.tools or {}) do
      -- 同じツールを複数の言語が使う。重複があると、導入の完了を待つ処理が終わらない
      if not vim.list_contains(merged.tools, tool) then
        table.insert(merged.tools, tool)
      end
    end
    table.insert(merged.dap, lang.dap)
    for _, field in ipairs({
      "servers",
      "formatters",
      "formatter_config",
      "save",
      "on_type",
      "cinoptions",
      "postfix",
      "linters",
    }) do
      for key, value in pairs(lang[field] or {}) do
        assert(merged[field][key] == nil, ("%s.%s is defined twice (second: lang/%s.lua)"):format(field, key, name))
        merged[field][key] = value
      end
    end
  end
  return merged
end

return M
