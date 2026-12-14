-- 言語をまたいで使う LSP、整形、リンター、補完。言語ごとの設定は plugins/lang/*.lua にある
local lang = require("config.lang").all()

--- ツールの不足を確かめる日か。前回から 24 時間たったか、一覧が変わったときだけ真。
--- 確認のための Mason のレジストリの読み込みは画面を止めるので、毎回の起動では行わない
local function tools_check_due()
  local stamp = vim.fs.joinpath(vim.fn.stdpath("state"), "mason-tools-checked")
  local list = table.concat(lang.tools, " ")
  local stat = vim.uv.fs_stat(stamp)
  if stat and os.time() - stat.mtime.sec < 24 * 60 * 60 and vim.fn.readfile(stamp)[1] == list then
    return false
  end
  vim.fn.writefile({ list }, stamp)
  return true
end

--- 閉じた折りたたみなら中身を、言語サーバーがあれば説明を出す。どちらでもなければ標準の K
local function hover()
  if vim.fn.foldclosed(".") ~= -1 and require("ufo").peekFoldedLinesUnderCursor() then
    return
  end
  if #vim.lsp.get_clients({ bufnr = 0, method = "textDocument/hover" }) > 0 then
    vim.cmd("Lspsaga hover_doc")
  else
    vim.cmd("normal! K")
  end
end

local function map_lspsaga_keys()
  for lhs, map in pairs({
    gf = { "Lspsaga finder", "LSP finder" },
    gd = { "Lspsaga goto_definition", "Go to definition" },
    ["<C-]>"] = { "Lspsaga goto_definition", "Go to definition" },
    rn = { "Lspsaga rename", "Rename symbol" },
    ["<space>e"] = { "Lspsaga show_line_diagnostics", "Line diagnostics" },
    ["g["] = { "Lspsaga diagnostic_jump_prev", "Previous diagnostic" },
    ["g]"] = { "Lspsaga diagnostic_jump_next", "Next diagnostic" },
  }) do
    vim.keymap.set("n", lhs, "<cmd>" .. map[1] .. "<CR>", { silent = true, desc = map[2] })
  end
  vim.keymap.set("n", "<C-T>", "<C-o>", { silent = true, desc = "Jump back" })
end

local function check_names_on_save()
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = vim.api.nvim_create_augroup("jev", { clear = true }),
    callback = function(args)
      require("config.jev").on_save(args.buf)
    end,
  })
end

--- 言語によらないコード操作のキー。サーバーの無いバッファでは、無いことを知らせる
local function map_code_keys()
  local function code(name)
    return function()
      require("config.code")[name]()
    end
  end
  for lhs, map in pairs({
    ["<leader>ca"] = { code("actions"), "Code actions", { "n", "x" } },
    ["<M-CR>"] = { code("actions"), "Code actions", { "n", "x" } },
    ["<leader>ci"] = {
      function()
        require("config.imports").add_missing()
      end,
      "Add missing imports",
    },
    ["<leader>co"] = { code("organize_imports"), "Organize imports" },
    ["<leader>cf"] = { code("fix_all"), "Fix all" },
    ["<leader>cr"] = { code("rename"), "Rename symbol" },
    ["<leader>cj"] = {
      function()
        require("config.jev").check()
      end,
      "Check names with jev-lint",
    },
  }) do
    vim.keymap.set(map[3] or "n", lhs, map[1], { silent = true, desc = map[2] })
  end
end

return {
  -- Mason (言語サーバーとツールの導入)
  {
    "williamboman/mason.nvim",
    build = ":MasonUpdate",
    cmd = { "Mason", "MasonInstall", "MasonUninstall", "MasonUninstallAll", "MasonUpdate", "MasonLog" },
    opts = {
      PATH = "skip", -- base.lua が起動時に加える
      ui = {
        icons = {
          package_installed = "✓",
          package_pending = "➜",
          package_uninstalled = "✗",
        },
      },
      -- Roslyn LSP用カスタムレジストリ
      registries = {
        "github:mason-org/mason-registry",
        "github:Crashdummyy/mason-registry",
      },
    },
  },
  {
    "WhoIsSethDaniel/mason-tool-installer.nvim",
    dependencies = { "williamboman/mason.nvim" },
    cmd = {
      "MasonToolsInstall",
      "MasonToolsInstallSync",
      "MasonToolsUpdate",
      "MasonToolsUpdateSync",
      "MasonToolsClean",
    },
    init = function()
      vim.api.nvim_create_autocmd("User", {
        pattern = "VeryLazy",
        once = true,
        callback = function()
          vim.defer_fn(function()
            if tools_check_due() then
              require("mason-tool-installer").run_on_start()
            end
          end, 3000)
        end,
      })
    end,
    opts = {
      ensure_installed = lang.tools,
      auto_update = false,
      run_on_start = true,
      integrations = { ["mason-lspconfig"] = false, ["mason-null-ls"] = false, ["mason-nvim-dap"] = false },
    },
  },

  -- 言語サーバーの定義（cmd、root_dir）。最初に使う filetype を開いたときに config/lsp.lua が読み込む
  {
    "neovim/nvim-lspconfig",
    lazy = true,
    init = function()
      require("config.lsp").setup(lang.servers)
      -- サイン、診断の表示
      require("utils.signs").setup_diagnostics()
    end,
  },

  -- LSP UI強化
  {
    "nvimdev/lspsaga.nvim",
    cmd = "Lspsaga",
    dependencies = {
      "nvim-treesitter/nvim-treesitter",
      "nvim-tree/nvim-web-devicons",
    },
    init = function()
      -- attach より後に割り当てると、最初のバッファでは本体が K を先に取る
      vim.keymap.set("n", "K", hover, { silent = true, desc = "Hover documentation or folded lines" })
      map_code_keys()
      check_names_on_save()
      vim.api.nvim_create_autocmd("LspAttach", {
        once = true,
        callback = function()
          map_lspsaga_keys()
          -- 最初の K や gd を待たせないよう、attach の処理が済んでから読み込む
          vim.defer_fn(function()
            require("lazy").load({ plugins = { "lspsaga.nvim" } })
          end, 100)
        end,
      })
    end,
    config = function()
      map_lspsaga_keys() -- キーバインド一覧の抽出は、attach せずに本体だけを読み込む
      require("lspsaga").setup({
        ui = {
          border = "rounded",
          code_action = "💡",
        },
        lightbulb = { enable = false },
        symbol_in_winbar = { enable = false },
        finder = {
          edit = { "o", "<CR>" },
          vsplit = "s",
          split = "i",
          tabe = "t",
          quit = { "q", "<ESC>" },
        },
        diagnostic = {
          show_code_action = false,
          show_source = true,
        },
      })
    end,
  },
  {
    "folke/trouble.nvim",
    cmd = { "Trouble" },
    keys = {
      { "<leader>tt", "<cmd>Trouble quickfix toggle<cr>", desc = "Open a quickfix" },
    },
    dependencies = { "nvim-tree/nvim-web-devicons" },
    config = function()
      require("trouble").setup({
        auto_open = false,
        auto_close = false,
        auto_preview = true,
        auto_jump = {},
        mode = "quickfix",
        severity = vim.diagnostic.severity.ERROR,
        cycle_results = false,
      })
      vim.api.nvim_create_autocmd("User", {
        pattern = { "XcodebuildBuildFinished", "XcodebuildTestsFinished" },
        callback = function(event)
          if event.data.cancelled then
            return
          end
          local trouble = require("trouble")
          if event.data.success then
            trouble.close()
          elseif not event.data.failedCount or event.data.failedCount > 0 then
            if next(vim.fn.getqflist()) then
              trouble.open({ focus = false })
            else
              trouble.close()
            end
            trouble.refresh()
          end
        end,
      })
    end,
  },

  -- Linter
  {
    "mfussenegger/nvim-lint",
    event = { "BufWritePost", "BufReadPost", "InsertLeave" },
    config = function()
      local lint = require("lint")
      lint.linters_by_ft = lang.linters
      vim.api.nvim_create_autocmd({ "BufWritePost", "BufReadPost", "InsertLeave" }, {
        group = vim.api.nvim_create_augroup("nvim-lint", { clear = true }),
        callback = function(args)
          lint.try_lint()
          -- yaml のうち GitHub Actions のワークフローだけ
          if
            vim.fs.normalize(args.file):find(".github/workflows/", 1, true) and vim.fn.executable("actionlint") == 1
          then
            lint.try_lint("actionlint")
          end
        end,
      })
    end,
  },

  -- Formatter
  {
    "stevearc/conform.nvim",
    event = { "BufWritePre" },
    cmd = { "ConformInfo" },
    keys = {
      {
        "<leader>fmt",
        function()
          local ft = vim.bo.filetype ~= "" and vim.bo.filetype or "no filetype"
          local result
          -- conform 自身の通知と重ならないよう quiet にし、結果はここで 1 回だけ通知する
          local ran = require("conform").format(
            { lsp_format = "fallback", async = false, timeout_ms = 3000, quiet = true },
            function(err, did_edit)
              result = { err = err, did_edit = did_edit }
            end
          )
          if not ran then
            vim.notify("No formatter available: " .. ft, vim.log.levels.WARN)
          elseif result and result.err then
            vim.notify("Format failed: " .. vim.trim(result.err), vim.log.levels.ERROR)
          elseif result and result.did_edit then
            vim.notify("Formatted")
          else
            vim.notify("Already formatted")
          end
        end,
        mode = { "n", "v" },
        desc = "Format file or range",
      },
    },
    config = function()
      require("conform").setup({
        formatters_by_ft = lang.formatters,
        formatters = lang.formatter_config,
        format_on_save = function(bufnr)
          if not require("config.format").on_save(bufnr) then
            return
          end
          return { timeout_ms = 500, lsp_format = "fallback" }
        end,
      })
    end,
  },

  -- 補完
  {
    "saghen/blink.cmp",
    version = "1.*", -- v2 は互換性の無い変更が続いている
    event = { "InsertEnter", "CmdlineEnter" },
    dependencies = { "rafamadriz/friendly-snippets" },
    opts = {
      keymap = {
        preset = "none",
        ["<C-u>"] = { "scroll_documentation_up", "fallback" },
        ["<C-b>"] = { "scroll_documentation_down", "fallback" },
        -- 候補が出ていなければ出す。macOS では C-Space を入力ソースの切り替えが使う
        ["<C-p>"] = { "show", "select_prev" },
        ["<C-n>"] = { "show", "select_next" },
        ["<C-e>"] = { "cancel", "fallback" },
        ["<CR>"] = {
          function(cmp)
            -- 打ち終えた `end` などで確定すると、改行に Enter が 2 回要る
            return not require("config.completion").typed_out(cmp) and cmp.accept()
          end,
          "fallback",
        },
        ["<Tab>"] = {
          function(cmp)
            -- スニペットの入力中に先頭を確定すると、次の欄へ移れない
            if cmp.snippet_active() then
              return cmp.accept()
            end
            local snippet = require("config.completion").same_name_snippet(cmp)
            if snippet then
              return cmp.accept({ index = snippet })
            end
            return cmp.select_and_accept()
          end,
          "snippet_forward",
          "fallback",
        },
        ["<S-Tab>"] = {
          "snippet_backward",
          function()
            return vim.keycode("<C-d>")
          end,
        },
      },
      completion = {
        list = {
          selection = {
            preselect = function()
              return require("config.completion").preselect()
            end,
            auto_insert = true,
          },
        },
        keyword = { range = "full" }, -- 確定したとき、カーソルの後ろに残る単語も置き換える
        documentation = { auto_show = true, window = { border = "rounded" } },
        menu = {
          border = "rounded",
          draw = { columns = { { "label", "label_description", gap = 1 }, { "kind_icon" } } },
        },
        ghost_text = { enabled = true, show_without_selection = true }, -- Tab で確定する候補を見せる
      },
      signature = { enabled = true },
      snippets = {
        jump = function(direction)
          require("config.completion").jump_snippet(direction)
        end,
      },
      sources = {
        default = { "lsp", "snippets", "buffer", "path" },
        -- 数字だけでは候補を出さない（C-n では出る）。Tab が字下げにならず、数字を含む名前に置き換わる
        min_keyword_length = function(ctx)
          return ctx.get_keyword():find("^%d+$") and math.huge or 0
        end,
        providers = {
          lsp = {
            fallbacks = {}, -- 既定では、LSP の候補があると buffer の単語を出さない
            async = true, -- 既定では、LSP の応答を最長 2 秒待ってからメニューを出す
            override = {
              get_completions = function(source, ctx, callback)
                return require("config.postfix").get_completions(source, ctx, callback)
              end,
              execute = function(source, ctx, item, callback, accept)
                source:execute(ctx, item, callback, function()
                  if item.postfix then
                    accept(ctx, require("config.postfix").finish(item))
                  else
                    -- 値を返さない関数の呼び出しへ ; を加える
                    local finished, after = require("config.pairs").finish_call(item)
                    accept(ctx, finished)
                    if after then
                      after()
                    end
                  end
                end)
              end,
            },
          },
          snippets = {
            should_show_items = function(ctx)
              return not require("config.completion").after_member_access(ctx)
            end,
          },
        },
      },
      -- Rust の照合ライブラリを入れられない環境では Lua 版を使う
      fuzzy = {
        implementation = "prefer_rust",
        sorts = function()
          return require("config.postfix").sorts()
        end,
      },
      cmdline = {
        keymap = {
          preset = "none",
          ["<Tab>"] = { "show", "select_and_accept" },
          ["<C-n>"] = { "select_next", "fallback" },
          ["<C-p>"] = { "select_prev", "fallback" },
        },
        completion = {
          list = { selection = { preselect = false, auto_insert = true } },
          menu = { auto_show = true },
        },
      },
    },
  },
}
