-- nvim-treesitter (main) で入れるパーサーの一覧と、その install の起動
-- CI の bootstrap は ensure_installed():wait() で完了を待つ
local M = {}

-- swift is generated from grammar definitions via the tree-sitter
-- CLI, which fails on CI runners; retries on every startup would
-- pollute the smoke test's stderr. Local installs are unaffected.
M.ignored = vim.env.CI and { swift = true } or {}

M.parsers = vim.tbl_filter(function(lang)
  return not M.ignored[lang]
end, {
  "bash",
  "c",
  "c_sharp",
  "cmake",
  "comment",
  "cpp",
  "css",
  "csv",
  "dockerfile",
  "editorconfig",
  "gdshader",
  "git_config",
  "gitattributes",
  "gitcommit",
  "gitignore",
  "go",
  "gomod",
  "gosum",
  "gotmpl",
  "gowork",
  "haskell",
  "hlsl",
  "html",
  "javascript",
  "json",
  "lua",
  "markdown",
  "markdown_inline",
  "python",
  "regex",
  "rust",
  "sql",
  "swift",
  "toml",
  "tsx",
  "typescript",
  "vim",
  "vimdoc",
  "xml",
  "yaml",
})

local wanted = {}
for _, lang in ipairs(M.parsers) do
  wanted[lang] = true
end

-- 1 つのプロセスで同じパーサーの install を 2 回走らせると、同じ一時ディレクトリを取り合って失敗する。
-- 一度作った task を使い回す
local all_task
local lang_tasks = {}

function M.ensure_installed()
  all_task = all_task or require("nvim-treesitter").install(M.parsers)
  return all_task
end

--- 開いたファイルの言語のパーサーを入れる。一覧にある言語は ensure_installed の task を待つ
function M.install(lang)
  if wanted[lang] then
    return M.ensure_installed()
  end
  lang_tasks[lang] = lang_tasks[lang] or require("nvim-treesitter").install(lang)
  return lang_tasks[lang]
end

-- クエリのコンパイルは、言語ごとに最初の 1 回だけ、種類によっては 100 ms 以上画面を止める
M.QUERIES = { "highlights", "injections", "indents" }

--- クエリを 1 種類ずつコンパイルする。種類の間で画面の更新と入力を処理させる。
--- 2 回目以降は Neovim が結果を使い回すので、すぐ終わる
---@param lang string
---@param done fun()
---@param i? integer 次にコンパイルする QUERIES の番号。1 ずつ増え、末尾を超えると終わる
local function compile(lang, done, i)
  i = i or 1
  if i > #M.QUERIES then
    return done()
  end
  -- vim.schedule の連鎖は、画面を更新せずに続けて実行されることがある。タイマーなら必ず間が空く
  vim.defer_fn(function()
    pcall(vim.treesitter.query.get, lang, M.QUERIES[i])
    compile(lang, done, i + 1)
  end, 1)
end

---@param buf integer
---@param lang string
local function start(buf, lang)
  if not vim.api.nvim_buf_is_valid(buf) or not pcall(vim.treesitter.start, buf, lang) then
    return
  end
  local cinoptions = require("config.lang").all().cinoptions[vim.bo[buf].filetype]
  if cinoptions then
    vim.bo[buf].cinoptions = cinoptions(buf)
    vim.bo[buf].indentexpr = "v:lua.require'config.indent'.c()"
  -- indents クエリの無い言語で indentexpr を差し替えると、インデントが計算されなくなる
  elseif vim.treesitter.query.get(lang, "indents") then
    vim.bo[buf].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
  end
end

--- パーサーがあれば、本文の表示を先に済ませてから色付けを始める
---@param buf integer
---@param lang string
---@return boolean パーサーがあるか
function M.attach(buf, lang)
  if not vim.treesitter.language.add(lang) then
    return false
  end
  compile(lang, function()
    start(buf, lang)
  end)
  return true
end

return M
