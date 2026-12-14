-- hdb 0.15 は runInTerminal で、ラッパーではなく実体の bin/hdb（external-interpreter と proxy）を起動させる。
-- 実体はラッパーが設定する DYLD_LIBRARY_PATH を持たないと GHC の dylib を読めずに落ち、デバッグが始まらない。
-- PATH 上の hdb（ラッパー）に差し替えて起動する
---@param session dap.Session
local function run_hdb_terminal_via_wrapper(session)
  if session.config.type ~= "haskell-debugger" then
    return
  end
  -- nvim-dap は reverse request の処理を session ごとのこの表から引く。公開の差し替え口
  -- （adapter.reverse_request_handlers）は既定の runInTerminal と重なるとエラーになるので使えない
  local handlers = session.handlers.reverse_requests
  local run_in_terminal = handlers.runInTerminal
  handlers.runInTerminal = function(s, request)
    local args = request.arguments.args
    if args[1] and args[1]:match("/bin/hdb$") then
      args[1] = vim.fn.exepath("hdb")
    end
    return run_in_terminal(s, request)
  end
end

---@return string パッケージかプロジェクトの root。見つからなければ cwd
local function haskell_root()
  return vim.fs.root(0, function(name)
    return name == "cabal.project" or name == "stack.yaml" or name:match("%.cabal$") ~= nil
  end) or vim.fn.getcwd()
end

-- haskell-tools は cabal.project か stack.yaml のある場所しか探さず、cabal.project の `packages: .` も読めない。
-- そのときでも、開いているファイルの main をデバッグできるようにする
local current_file_config = {
  type = "haskell-debugger",
  request = "launch",
  name = "hdb: このファイルの main",
  projectRoot = haskell_root,
  entryFile = function()
    local file = vim.api.nvim_buf_get_name(0)
    return vim.fs.relpath(haskell_root(), file) or file
  end,
  entryPoint = "main",
  entryArgs = {},
  extraGhcArgs = {},
}

local function setup_dap()
  local ok, dap = pcall(require, "dap")
  if not ok then
    return
  end
  -- listeners は要求の応答を受けたときに呼ばれる。runInTerminal は launch の応答より先に届くので、initialize で差し替える
  dap.listeners.before.initialize["hdb-wrapper"] = run_hdb_terminal_via_wrapper
  local configs = dap.configurations.haskell or {}
  for _, config in ipairs(configs) do
    if config.name == current_file_config.name then
      return
    end
  end
  table.insert(configs, current_file_config)
  dap.configurations.haskell = configs
end

---@type Lang
return {
  plugins = {
    -- Haskell Tools (HLS integration)
    {
      "mrcjkb/haskell-tools.nvim",
      version = "^11",
      ft = { "haskell", "lhaskell", "cabal", "cabalproject" },
      init = function()
        vim.g.haskell_tools = {
          hls = {
            on_attach = function(client, bufnr)
              local ht = require("haskell-tools")
              setup_dap()
              local opts = { buffer = bufnr, silent = true }

              vim.keymap.set("n", "gd", vim.lsp.buf.definition, opts)
              vim.keymap.set("n", "gr", vim.lsp.buf.references, opts)
              vim.keymap.set("n", "K", vim.lsp.buf.hover, opts)
              vim.keymap.set("n", "<leader>ca", vim.lsp.buf.code_action, opts)
              vim.keymap.set("n", "<leader>rn", vim.lsp.buf.rename, opts)

              vim.keymap.set("n", "<leader>hs", ht.hoogle.hoogle_signature, opts)
              vim.keymap.set("n", "<leader>he", ht.lsp.buf_eval_all, opts)
              vim.keymap.set("n", "<leader>hr", ht.repl.toggle, opts)
            end,
            settings = {
              haskell = {
                formattingProvider = "fourmolu",
                checkProject = true,
              },
            },
          },
          tools = {
            repl = {
              handler = "builtin",
              prefer = function()
                return vim.fn.executable("stack") == 1 and "stack" or "cabal"
              end,
            },
            hover = {
              stylize_markdown = true,
            },
          },
        }
      end,
    },
  },
  formatters = { haskell = { "fourmolu" } },
  save = { haskell = true },
}
