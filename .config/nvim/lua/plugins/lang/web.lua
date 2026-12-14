-- TypeScript、JavaScript、HTML、CSS とフレームワーク（React、Tailwind、Biome）
local format = require("config.format")
local scripts = { "javascript", "javascriptreact", "typescript", "typescriptreact" }
local styles = { "css", "scss", "less" }

local LOCKS = { "package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lockb", "bun.lock" }

local formatters, save = {}, {}
local configs = vim.list_extend(vim.list_slice(format.BIOME_FILES), format.PRETTIER_FILES)
for _, ft in ipairs(vim.list_extend({ "css", "scss" }, scripts)) do
  formatters[ft] = format.web
  save[ft] = configs
end
-- Biome は less を整形できず、html の整形は既定で無効
for _, ft in ipairs({ "html", "less" }) do
  formatters[ft] = format.prettier
  save[ft] = format.PRETTIER_FILES
end

-- PATH の tsc は 6 以前のことがあり、その場合は --lsp を受け付けない。Mason の版を名指しする
local mason_tsc = vim.fs.joinpath(vim.fn.stdpath("data"), "mason", "bin", "tsc")

local TS_PACKAGE = "/node_modules/typescript/package.json"

--- プロジェクトに入っている TypeScript のメジャーバージョンと、それがある node_modules の親
---@param path string 調べ始めるファイルかディレクトリ
---@return integer? major
---@return string? dir
local function installed_ts(path)
  local dir = vim.fs.root(path, function(name, parent)
    return name == "node_modules" and vim.uv.fs_stat(parent .. TS_PACKAGE) ~= nil
  end)
  if not dir then
    return nil
  end
  local major = vim.fn.readblob(dir .. TS_PACKAGE):match('"version"%s*:%s*"(%d+)')
  return tonumber(major), dir
end

--- TypeScript を受け持つサーバーの root。Deno のプロジェクトでは denols が受け持つので nil
---@param bufnr integer
---@return string?
local function ts_root(bufnr)
  local lock = vim.fs.root(bufnr, { LOCKS })
  local deno = vim.fs.root(bufnr, { "deno.json", "deno.jsonc" })
  if deno and (not lock or #deno >= #lock) then
    return nil
  end
  return lock or vim.fs.root(bufnr, { "tsconfig.json", "package.json", ".git" }) or vim.fn.getcwd()
end

--- サーバーをプロジェクトの TypeScript の版で選ぶ。5 以前は vtsls、6 以降と未導入は tsc --lsp。
--- 6 で compilerOptions の既定（types など）が変わったので、5 のプロジェクトに 7 を当てると偽のエラーが出る
---@param legacy boolean 5 以前を受け持つ側か
local function ts_root_dir(legacy)
  return function(bufnr, on_dir)
    local root = ts_root(bufnr)
    if root and ((installed_ts(vim.api.nvim_buf_get_name(bufnr)) or 7) < 6) == legacy then
      on_dir(root)
    end
  end
end

--- プロジェクトの TypeScript が 7 以降ならそれを、違えば Mason の版を使う。
--- lspconfig の定義は `tsc --version` の終了を待つので、開くたびに画面が止まる
local function start_tsc(dispatchers, config)
  local major, dir = installed_ts(config.root_dir)
  local bin = major and major >= 7 and dir .. "/node_modules/.bin/tsc" or mason_tsc
  return vim.lsp.rpc.start({ bin, "--lsp", "--stdio" }, dispatchers, { cwd = config.root_dir })
end

--- node_modules/.bin を上の階層へ探す。モノレポでは、開いたファイルから離れた場所にある
---@param dir string
---@return string?
local function biome_bin(dir)
  local root = vim.fs.root(dir, function(name, path)
    return name == "node_modules" and vim.fn.executable(path .. "/node_modules/.bin/biome") == 1
  end)
  if root then
    return root .. "/node_modules/.bin/biome"
  end
  return vim.fn.executable("biome") == 1 and "biome" or nil
end

--- biome の設定があり、実行ファイルも見つかるときだけ起動する。npm install の前に開いてもエラーにしない
local function biome_root(bufnr, on_dir)
  local config = vim.fs.root(bufnr, { format.BIOME_FILES })
  if config and biome_bin(config) then
    on_dir(vim.fs.root(bufnr, { LOCKS }) or config)
  end
end

--- Tailwind の設定ファイルか、package.json に依存があるプロジェクトだけ。
--- lspconfig の定義は .git があれば起動する
local function tailwind_root(bufnr, on_dir)
  local root = vim.fs.root(bufnr, function(name, dir)
    if name:find("^tailwind%.config%.") then
      return true
    end
    if name ~= "package.json" then
      return false
    end
    local ok, text = pcall(vim.fn.readblob, vim.fs.joinpath(dir, name))
    return ok and (text:find('"tailwindcss"', 1, true) or text:find('"@tailwindcss/', 1, true)) ~= nil
  end)
  if root then
    on_dir(root)
  end
end

---@type Lang
return {
  servers = {
    tsc = {
      ft = scripts,
      exe = { "node", mason_tsc },
      config = { cmd = start_tsc, root_dir = ts_root_dir(false) },
    },
    vtsls = {
      ft = scripts,
      exe = { "node", "vtsls" },
      config = {
        root_dir = ts_root_dir(true),
        settings = { vtsls = { autoUseWorkspaceTsdk = true } },
      },
    },
    -- プロジェクトの node_modules にある biome を使う。版が 1 系と 2 系に分かれるので、共通の版は入れない
    biome = {
      ft = vim.list_extend({ "css", "json", "jsonc" }, scripts),
      config = {
        cmd = function(dispatchers, config)
          return vim.lsp.rpc.start({ biome_bin(config.root_dir) or "biome", "lsp-proxy" }, dispatchers)
        end,
        root_dir = biome_root,
      },
    },
    html = {
      ft = { "html" },
      exe = { "node", "vscode-html-language-server" },
      -- style と script の中の検査は、設定を渡さないと動かない
      config = {
        settings = {
          html = { validate = { styles = true, scripts = true } },
          css = { validate = true },
          javascript = { validate = { enable = true } },
        },
      },
    },
    cssls = {
      ft = vim.list_extend({ "uss" }, styles),
      exe = { "node", "vscode-css-language-server" },
      config = {
        get_language_id = function(_, ft)
          return ft == "uss" and "css" or ft
        end,
      },
    },
    tailwindcss = {
      ft = vim.list_extend({ "html", "css", "scss" }, scripts),
      exe = { "node", "tailwindcss-language-server" },
      config = { root_dir = tailwind_root },
    },
  },
  tools = { "tsc", "vtsls", "html-lsp", "css-lsp", "tailwindcss-language-server", "prettier" },
  formatters = formatters,
  save = save,
}
