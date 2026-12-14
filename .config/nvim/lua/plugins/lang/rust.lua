-- rust-analyzer は rustup のコンポーネントを使い、Mason では入れない。
-- Mason 版はプロジェクトのツールチェーンと版がずれ、proc-macro の展開などが壊れる。
-- 入れ方: rustup component add rust-analyzer rust-src

local function rust_keymaps(bufnr)
  local function map(lhs, rhs, desc)
    vim.keymap.set("n", lhs, rhs, { buffer = bufnr, silent = true, desc = desc })
  end
  local function rust_lsp(...)
    local args = { ... }
    return function()
      vim.cmd.RustLsp(args)
    end
  end

  for _, lhs in ipairs({ "<leader>ca", "<M-CR>" }) do
    map(lhs, rust_lsp("codeAction"), "Rust: code action (grouped)")
  end
  map("<leader>re", rust_lsp("explainError", "current"), "Rust: explain error code (rustc --explain)")
  map("<leader>rf", rust_lsp("renderDiagnostic", "current"), "Rust: full diagnostic as cargo prints it")
  map("<leader>rr", rust_lsp("run"), "Rust: run target under cursor")
  map("<leader>rR", rust_lsp("runnables"), "Rust: pick a runnable")
  map("<leader>rd", rust_lsp("debug"), "Rust: debug target under cursor")
  map("<leader>rD", rust_lsp("debuggables"), "Rust: pick a debuggable")
  map("<leader>rt", rust_lsp("testables"), "Rust: pick a test")
  map("<leader>rm", rust_lsp("expandMacro"), "Rust: expand macro")
  map("<leader>rc", rust_lsp("openCargo"), "Rust: open Cargo.toml")
  map("<leader>rp", rust_lsp("parentModule"), "Rust: parent module")
  map("<leader>ro", rust_lsp("openDocs"), "Rust: open docs.rs")

  -- dap の構成は自動で読み込まない（下の autoload_configurations）。
  -- セッションが無いときは、rust-analyzer から debuggables を取り直して選ばせる
  map("<F5>", function()
    local ok, dap = pcall(require, "dap")
    if ok and dap.session() then
      dap.continue()
    else
      vim.cmd.RustLsp("debuggables")
    end
  end, "Debug: continue, or pick a Rust debuggable")
end

---@type Lang
return {
  plugins = {
    {
      "mrcjkb/rustaceanvim",
      version = "^9",
      ft = "rust",
      init = function()
        -- 関数にすると、最初の Rust バッファを開いたときに評価される
        vim.g.rustaceanvim = function()
          -- Debug の code lens は、設定の評価時に nvim-dap が読み込み済みのときだけ出る
          pcall(require, "dap")

          ---@type rustaceanvim.Opts
          return {
            tools = {
              test_executor = "neotest",
            },
            -- 自動の読み込みは、起動のたびに全ての実行ファイルとテストを cargo build する。
            -- その build が target ディレクトリを使っている間に保存すると、clippy の診断が出ないことがある
            dap = {
              autoload_configurations = false,
            },
            server = {
              on_attach = function(_, bufnr)
                vim.lsp.inlay_hint.enable(true, { bufnr = bufnr })
                vim.lsp.codelens.enable(true, { bufnr = bufnr })
                rust_keymaps(bufnr)
              end,
              default_settings = {
                ["rust-analyzer"] = {
                  -- 既定では出ない、所有権と借用の暗黙の動作を表示する
                  inlayHints = {
                    bindingModeHints = { enable = true },
                    closureCaptureHints = { enable = true },
                    closureReturnTypeHints = { enable = "with_block" },
                    implicitDrops = { enable = true },
                    lifetimeElisionHints = { enable = "skip_trivial", useParameterNames = true },
                  },
                },
              },
            },
          }
        end
      end,
    },

    -- Cargo.toml の依存の版、features の補完と更新
    {
      "saecki/crates.nvim",
      tag = "stable",
      event = { "BufRead Cargo.toml" },
      opts = {
        completion = {
          crates = { enabled = true },
        },
        lsp = {
          enabled = true,
          actions = true,
          completion = true,
          hover = true,
        },
      },
    },
  },
  tools = { "codelldb" },
  save = { rust = true }, -- rust-analyzer 経由の rustfmt
}
