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
  "c_sharp",
  "comment",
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
  "typescript",
  "vim",
  "vimdoc",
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

return M
