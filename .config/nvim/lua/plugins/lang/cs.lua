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

vim.api.nvim_create_autocmd("FileType", {
  pattern = "cs",
  callback = function(args)
    require("config.csharpier").warm(vim.api.nvim_buf_get_name(args.buf))
  end,
})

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
}
