-- C# と Razor
vim.api.nvim_create_autocmd("FileType", {
  pattern = { "cs", "razor" },
  once = true,
  callback = function()
    -- roslyn.nvim の既定から --daemon-mode を除く。共有サーバーは Neovim を閉じても残り、
    -- 次に開いたときに型を解決できない（補完と型エラーが出ない）。
    -- 関数にすると、実行ファイルが無いマシンで起動エラーになる
    vim.lsp.config("roslyn", {
      cmd = {
        "roslyn-language-server" .. (vim.fn.has("win32") == 1 and ".cmd" or ""),
        "--stdio",
        "--clientProcessId",
        tostring(vim.uv.os_getpid()),
        "--extensionLogDirectory",
        vim.fs.joinpath(vim.fn.stdpath("log"), "roslyn"),
      },
    })
  end,
})

--- C# の慣習に合わせて 4 文字で字下げする。roslyn の整形も、この幅を使う
---@param buf integer
local function set_indent(buf)
  vim.bo[buf].shiftwidth, vim.bo[buf].tabstop = 4, 4
  -- ファイルを開いたときは、この後に本体が .editorconfig を読む。それより後に呼ばれたときは、読み直さないと 4 に戻る
  if type(vim.b[buf].editorconfig) == "table" then
    require("editorconfig").config(buf)
  end
end

vim.api.nvim_create_autocmd("FileType", {
  pattern = "cs",
  callback = function(args)
    set_indent(args.buf)
    require("config.csharpier").warm(vim.api.nvim_buf_get_name(args.buf))
  end,
})

-- sessionoptions の localoptions は字下げの幅も保存する。2 文字で保存したセッションを開いても 4 文字にする
vim.api.nvim_create_autocmd("SessionLoadPost", {
  callback = function()
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.bo[buf].filetype == "cs" then
        set_indent(buf)
      end
    end
  end,
})

-- ReSharper の C# の一覧にあるもののうち、この場の書き換えだけで済むもの
---@type table<string, PostfixTemplate>
local POSTFIX = {
  ["if"] = { "if (<expr>)\n{\n\t$0\n}", statement = true },
  ["else"] = { "if (!<operand>)\n{\n\t$0\n}", statement = true },
  ["while"] = { "while (<expr>)\n{\n\t$0\n}", statement = true },
  null = { "if (<operand> == null)\n{\n\t$0\n}", statement = true },
  notnull = { "if (<operand> != null)\n{\n\t$0\n}", statement = true },
  ["for"] = {
    "for (var ${1:i} = 0; $1 < <operand>.${2:Length}; $1++)\n{\n\t$0\n}",
    statement = true,
  },
  forr = {
    "for (var ${1:i} = <operand>.${2:Length} - 1; $1 >= 0; $1--)\n{\n\t$0\n}",
    statement = true,
  },
  foreach = { "foreach (var ${1:item} in <expr>)\n{\n\t$0\n}", statement = true },
  switch = { "switch (<expr>)\n{\n\t$0\n}", statement = true },
  lock = { "lock (<expr>)\n{\n\t$0\n}", statement = true },
  using = { "using (<expr>)\n{\n\t$0\n}", statement = true },
  var = { "var ${1:value} = <expr>;$0", statement = true },
  to = { "${1:target} = <expr>;$0", statement = true },
  ["return"] = { "return <expr>;$0", statement = true },
  yield = { "yield return <expr>;$0", statement = true },
  throw = { "throw <expr>;$0", statement = true },
  await = { "await <operand>$0" },
  ["not"] = { "!<operand>$0" },
  par = { "(<expr>)$0" },
  cast = { "((${1:Type}) <operand>)$0" },
  arg = { "${1:Method}(<expr>)$0" },
  parse = { "${1:int}.Parse(<expr>)$0" },
  tryparse = { "${1:int}.TryParse(<expr>, out var ${2:value})$0" },
  new = { "new <expr>($1)$0", type = true },
  typeof = { "typeof(<expr>)$0", type = true },
}

---@type Lang
return {
  plugins = {
    {
      "seblyng/roslyn.nvim",
      ft = { "cs", "razor" },
      opts = {
        filewatching = "off",
        broad_search = true,
      },
      init = function()
        -- Unity プロジェクトの .csproj が未インストールの Unity バージョンを参照している場合、
        -- インストール済みバージョンにフォールバックする
        vim.api.nvim_create_autocmd("FileType", {
          pattern = { "cs", "razor" },
          once = true,
          callback = function()
            local root = vim.fs.root(0, "ProjectSettings")
            if not root then
              return
            end
            local version_file = root .. "/ProjectSettings/ProjectVersion.txt"
            if vim.fn.filereadable(version_file) ~= 1 then
              return
            end
            local script = vim.fn.expand("~/dev/github.com/bigdra50/dotfiles/scripts/unity-fix-csproj.sh")
            if vim.fn.executable(script) == 1 then
              vim.fn.system({ script, root })
            end
          end,
        })
      end,
    },
  },
  tools = { "csharpier", "netcoredbg", "roslyn" }, -- roslyn は Crashdummyy のレジストリから入る
  formatters = { cs = { "csharpier" } },
  formatter_config = { csharpier = require("config.csharpier").formatter },
  save = { cs = true },
  on_type = { cs = true },
  postfix = {
    cs = {
      member = "member_access_expression",
      types = { "generic_name", "identifier", "member_access_expression", "predefined_type" },
      templates = POSTFIX,
    },
  },
}
