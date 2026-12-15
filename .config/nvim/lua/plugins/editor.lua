return {
  -- Treesitter
  {
    "nvim-treesitter/nvim-treesitter",
    branch = "main",
    -- main ブランチは遅延読み込みに対応しない
    lazy = false,
    build = ":TSUpdate",
    config = function()
      local ts = require("nvim-treesitter")
      local parsers = require("config.treesitter")
      -- 入っているものは何もしない。非同期なので起動を待たせない
      parsers.ensure_installed()

      -- 正規表現の syntax は、パーサーの無い filetype だけで読む。両方読むと、Treesitter に置き換わる分が無駄になる
      vim.cmd("syntax manual")

      local available = {}
      for _, lang in ipairs(ts.get_available()) do
        available[lang] = true
      end

      vim.api.nvim_create_autocmd("FileType", {
        group = vim.api.nvim_create_augroup("TreesitterAttach", { clear = true }),
        callback = function(args)
          local lang = vim.treesitter.language.get_lang(args.match)
          if lang and parsers.attach(args.buf, lang) then
            return
          end
          vim.bo[args.buf].syntax = args.match
          -- master の auto_install と同じく、未導入のパーサーは開いたときに入れる
          if lang and available[lang] and not parsers.ignored[lang] then
            parsers.install(lang):await(function(err)
              if err then
                return
              end
              vim.schedule(function()
                if vim.api.nvim_buf_is_valid(args.buf) then
                  parsers.attach(args.buf, lang)
                end
              end)
            end)
          end
        end,
      })
    end,
  },

  -- オートペア、タグ、サラウンド
  {
    "windwp/nvim-autopairs",
    event = "InsertEnter",
    config = function()
      require("config.pairs").setup({ disable_filetype = { "snacks_picker_input", "vim" } })
    end,
  },
  {
    "windwp/nvim-ts-autotag",
    event = "InsertEnter",
    dependencies = { "nvim-treesitter/nvim-treesitter" },
    opts = {
      -- タグを書かない言語。> の割り当てが、型引数の > を越える nvim-autopairs の割り当てを消す
      per_filetype = { rust = { enable_close = false }, typescript = { enable_close = false } },
    },
  },
  {
    "kylechui/nvim-surround",
    event = "VeryLazy",
    config = true,
  },

  -- 検索ハイライト強化
  {
    "kevinhwang91/nvim-hlslens",
    keys = { "/", "?", "*", "#", "n", "N" },
    config = function()
      require("hlslens").setup({
        calm_down = true,
        nearest_only = true,
      })
      local function opts(desc)
        return { noremap = true, silent = true, desc = desc }
      end
      vim.keymap.set(
        "n",
        "n",
        [[<Cmd>execute('normal! ' . v:count1 . 'n')<CR><Cmd>lua require('hlslens').start()<CR>]],
        opts("Next match with lens")
      )
      vim.keymap.set(
        "n",
        "N",
        [[<Cmd>execute('normal! ' . v:count1 . 'N')<CR><Cmd>lua require('hlslens').start()<CR>]],
        opts("Previous match with lens")
      )
      vim.keymap.set("n", "*", [[*<Cmd>lua require('hlslens').start()<CR>]], opts("Search word forward"))
      vim.keymap.set("n", "#", [[#<Cmd>lua require('hlslens').start()<CR>]], opts("Search word backward"))
      vim.keymap.set("n", "g*", [[g*<Cmd>lua require('hlslens').start()<CR>]], opts("Search partial word forward"))
      vim.keymap.set("n", "g#", [[g#<Cmd>lua require('hlslens').start()<CR>]], opts("Search partial word backward"))
    end,
  },
  {
    "simeji/winresizer",
    cmd = "WinResizerStartResize",
  },
  {
    "rmagatti/auto-session",
    lazy = false,
    config = function()
      local path_utils = require("utils.path")
      require("auto-session").setup({
        log_level = "error",
        session_lens = { picker = "snacks" },
        suppressed_dirs = {
          path_utils.home(),
          path_utils.join(path_utils.home(), "Projects"),
          path_utils.join(path_utils.home(), "Downloads"),
          "/",
        },
      })
    end,
  },

  -- デバッグ
  {
    "mfussenegger/nvim-dap",
    keys = {
      "<F5>",
      "<F9>",
      "<F10>",
      "<F11>",
      "<F12>",
      -- 読み込む前に押しても、ブレークポイントを置く。割り当ては config で入れ直す
      { "<leader>b", desc = "Toggle Breakpoint" },
      { "<leader>B", desc = "Toggle Message Breakpoint" },
    },
    config = function()
      local dap = require("dap")
      require("utils.signs").setup_dap()

      -- UI はセッションの開始時に読み込む。ブレークポイントを置くだけなら要らない
      dap.listeners.before.initialize["load_dapui"] = function()
        pcall(require, "dapui")
      end

      vim.keymap.set("n", "<F5>", dap.continue, { desc = "Debug: continue" })
      vim.keymap.set("n", "<F9>", dap.toggle_breakpoint, { desc = "Debug: toggle breakpoint" })
      vim.keymap.set("n", "<F10>", dap.step_over, { desc = "Debug: step over" })
      vim.keymap.set("n", "<F11>", dap.step_into, { desc = "Debug: step into" })
      vim.keymap.set("n", "<F12>", dap.step_out, { desc = "Debug: step out" })

      vim.keymap.set("n", "<leader>dc", dap.continue, { desc = "Continue" })
      vim.keymap.set("n", "<leader>dC", dap.run_to_cursor, { desc = "Run To Cursor" })
      vim.keymap.set("n", "<leader>ds", dap.step_over, { desc = "Step Over" })
      vim.keymap.set("n", "<leader>di", dap.step_into, { desc = "Step Into" })
      vim.keymap.set("n", "<leader>do", dap.step_out, { desc = "Step Out" })
      vim.keymap.set({ "n", "v" }, "<leader>dh", require("dap.ui.widgets").hover, { desc = "Hover" })
      vim.keymap.set({ "n", "v" }, "<leader>de", function()
        local ok, dapui = pcall(require, "dapui")
        if ok then
          dapui.eval()
        end
      end, { desc = "Eval" })

      vim.keymap.set("n", "<leader>b", dap.toggle_breakpoint, { desc = "Toggle Breakpoint" })
      vim.keymap.set("n", "<leader>B", function()
        dap.set_breakpoint(nil, nil, vim.fn.input("Log point message: "))
      end, { desc = "Toggle Message Breakpoint" })
      vim.keymap.set("n", "<leader>dx", dap.terminate, { desc = "Terminate debugger" })

      for _, setup in ipairs(require("config.lang").all().dap) do
        setup(dap)
      end
    end,
  },
  {
    "rcarriga/nvim-dap-ui",
    lazy = true,
    dependencies = {
      "nvim-dap",
      "nvim-neotest/nvim-nio",
    },
    config = function()
      local dapui = require("dapui")
      dapui.setup({
        controls = {
          element = "repl",
          enabled = true,
          icons = {
            disconnect = "",
            run_last = "",
            terminate = "⏹︎",
            pause = "⏸︎",
            play = "",
            step_into = "󰆹",
            step_out = "󰆸",
            step_over = "",
            step_back = "",
          },
        },
        floating = {
          border = "single",
          mappings = { close = { "q", "<Esc>" } },
        },
        icons = {
          collapsed = "",
          expanded = "",
          current_frame = "",
        },
        layouts = {
          {
            elements = {
              { id = "stacks", size = 0.25 },
              { id = "scopes", size = 0.25 },
              { id = "breakpoints", size = 0.25 },
              { id = "watches", size = 0.25 },
            },
            position = "left",
            size = 40,
          },
          {
            elements = {
              { id = "repl", size = 0.4 },
              { id = "console", size = 0.6 },
            },
            position = "bottom",
            size = 10,
          },
        },
      })

      local dap = require("dap")
      local group = vim.api.nvim_create_augroup("dapui_config", { clear = true })
      vim.api.nvim_create_autocmd("BufWinEnter", {
        group = group,
        pattern = { "DAP*", "\\[dap\\-repl\\]" },
        callback = function()
          vim.wo.fillchars = "eob: "
        end,
      })
      dap.listeners.after.event_initialized["dapui_config"] = function()
        dapui.open()
      end
      dap.listeners.before.event_terminated["dapui_config"] = function()
        dapui.close()
      end
      dap.listeners.before.event_exited["dapui_config"] = function()
        dapui.close()
      end
    end,
  },

  -- テストの一覧と結果の表示（アダプターは Rust だけ）
  {
    "nvim-neotest/neotest",
    dependencies = {
      "nvim-neotest/nvim-nio",
      "nvim-lua/plenary.nvim",
      "nvim-treesitter/nvim-treesitter",
    },
    cmd = "Neotest",
    keys = {
      {
        "<leader>tn",
        function()
          require("neotest").run.run()
        end,
        desc = "Test: run nearest",
      },
      {
        "<leader>tf",
        function()
          require("neotest").run.run(vim.fn.expand("%"))
        end,
        desc = "Test: run file",
      },
      {
        "<leader>ta",
        function()
          require("neotest").run.run(vim.uv.cwd())
        end,
        desc = "Test: run all",
      },
      {
        "<leader>tl",
        function()
          require("neotest").run.run_last()
        end,
        desc = "Test: run last",
      },
      {
        "<leader>td",
        function()
          require("neotest").run.run({ strategy = "dap" })
        end,
        desc = "Test: debug nearest",
      },
      {
        "<leader>tS",
        function()
          require("neotest").run.stop()
        end,
        desc = "Test: stop",
      },
      {
        "<leader>ts",
        function()
          require("neotest").summary.toggle()
        end,
        desc = "Test: toggle summary",
      },
      {
        "<leader>to",
        function()
          require("neotest").output.open({ enter = true, auto_close = true })
        end,
        desc = "Test: show output",
      },
      {
        "<leader>tO",
        function()
          require("neotest").output_panel.toggle()
        end,
        desc = "Test: toggle output panel",
      },
    },
    config = function()
      require("neotest").setup({
        adapters = {
          require("rustaceanvim.neotest"),
        },
      })
    end,
  },

  -- Git 統合
  {
    "aspeddro/gitui.nvim",
    cmd = "Gitui",
    opts = {
      window = {
        options = {
          width = 90,
          height = 80,
          border = "rounded",
        },
      },
    },
  },
  {
    "tpope/vim-fugitive",
    cmd = { "Git", "Gdiff", "Gstatus", "Gblame", "Gvdiffsplit" },
    keys = {
      -- <leader>b はブレークポイント、<leader>d はデバッガーのキー（<leader>dc など）の前半なので使わない
      { "<leader>gb", "<cmd>Git blame<CR>", desc = "Git blame" },
      { "<leader>gd", "<cmd>Gvdiffsplit<CR>", desc = "Git diff" },
      { "<leader>l", "<cmd>Git log --graph<CR><C-w>T", desc = "Git log" },
    },
  },
  {
    "lewis6991/gitsigns.nvim",
    event = { "BufReadPre", "BufNewFile" },
    config = function()
      require("gitsigns").setup({
        signs = {
          add = { text = "│" },
          change = { text = "│" },
          delete = { text = "_" },
          topdelete = { text = "‾" },
          changedelete = { text = "~" },
          untracked = { text = "┆" },
        },
        signs_staged = {
          add = { text = "│" },
          change = { text = "│" },
          delete = { text = "_" },
          topdelete = { text = "‾" },
          changedelete = { text = "~" },
          untracked = { text = "┆" },
        },
        on_attach = function(bufnr)
          local gs = require("gitsigns")
          local function map(lhs, rhs, desc)
            vim.keymap.set("n", lhs, rhs, { buffer = bufnr, desc = desc })
          end
          --- diff 表示中は、本体の ]c と [c で差分の間を移る
          local function nav(direction, diff_key)
            return function()
              if vim.wo.diff then
                vim.cmd.normal({ diff_key, bang = true })
              else
                gs.nav_hunk(direction)
              end
            end
          end
          map("]h", nav("next", "]c"), "Next git hunk")
          map("[h", nav("prev", "[c"), "Previous git hunk")
          map("<leader>gr", gs.reset_hunk, "Reset git hunk")
          map("<leader>gp", gs.preview_hunk, "Preview git hunk")
          map("<leader>gh", gs.toggle_linehl, "Toggle git line highlight")
        end,
      })
    end,
  },

  -- ファイルタイプ固有
  {
    "digitaltoad/vim-pug",
    ft = "pug",
  },
  -- 折りたたみ。範囲は Treesitter から得る（言語サーバーの起動を待たない）
  {
    "kevinhwang91/nvim-ufo",
    dependencies = { "kevinhwang91/promise-async" },
    event = "VeryLazy",
    init = function()
      -- ufo は、開いた状態を foldlevel で表せる範囲で管理する。小さいと、編集したときに勝手に閉じる
      vim.o.foldlevel = 99
      vim.o.foldlevelstart = 99
      -- ufo を使わずに保存したセッションは foldlevel=0 を持ち、開くとすべて閉じる
      vim.api.nvim_create_autocmd("SessionLoadPost", {
        group = vim.api.nvim_create_augroup("SessionFoldLevel", { clear = true }),
        callback = function()
          for _, win in ipairs(vim.api.nvim_list_wins()) do
            if vim.wo[win].foldlevel < 99 then
              vim.wo[win].foldlevel = 99
            end
          end
        end,
      })
    end,
    keys = {
      {
        "zR",
        function()
          require("ufo").openAllFolds()
        end,
        desc = "Open all folds",
      },
      {
        "zM",
        function()
          require("ufo").closeAllFolds()
        end,
        desc = "Close all folds",
      },
    },
    opts = {
      provider_selector = function(_, filetype)
        -- C# の #region は、言語サーバーだけが範囲を返す
        return filetype == "cs" and { "lsp", "treesitter" } or { "treesitter", "indent" }
      end,
      preview = { win_config = { winblend = 0, winhighlight = "Normal:NormalFloat" } },
    },
  },

  -- <leader> を押して止まると、続きのキーの一覧を出す
  {
    "emmanueltouzery/key-menu.nvim",
    event = "VeryLazy",
    config = function()
      local menu = require("key-menu")
      menu.set("n", "<leader>", { desc = "Show leader keys" })
      for key, desc in pairs({ a = "Claude", c = "Code", f = "Find", fm = "Format", g = "Git", t = "Test" }) do
        menu.set("n", "<leader>" .. key, { desc = desc })
      end
    end,
  },
}
