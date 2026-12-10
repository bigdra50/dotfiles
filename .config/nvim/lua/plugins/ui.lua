return {
  -- カラースキーム
  {
    "sainnhe/gruvbox-material",
    priority = 1000,
    config = function()
      vim.g.gruvbox_material_diagnostic_text_highlight = 1
      vim.g.gruvbox_material_diagnostic_line_highlight = 0
      vim.g.gruvbox_material_diagnostic_virtual_text = "colored"
      vim.g.gruvbox_material_current_word = "underline"
      vim.g.gruvbox_material_statusline_style = "mix"
      vim.g.gruvbox_material_transparent_background = 2
      vim.cmd.colorscheme("gruvbox-material")
    end,
  },
  {
    "sainnhe/everforest",
    lazy = true,
  },

  -- ステータスラインとタブ管理
  {
    "nvim-lualine/lualine.nvim",
    event = "VeryLazy",
    dependencies = { "nvim-tree/nvim-web-devicons" },
    config = function()
      local xcodebuild_device = function()
        local platform = vim.g.xcodebuild_platform or ""
        local device = vim.g.xcodebuild_device_name or ""
        if device == "" then
          return ""
        end
        local icons = {
          iOS = "",
          iPadOS = "",
          macOS = "",
          watchOS = "",
          tvOS = "󰟴",
          visionOS = "󰿄",
        }
        return (icons[platform] or "") .. " " .. device
      end
      require("lualine").setup({
        options = {
          theme = "auto",
          component_separators = { left = "", right = "" },
          section_separators = { left = "", right = "" },
        },
        sections = {
          lualine_x = {
            {
              xcodebuild_device,
              cond = function()
                return vim.bo.filetype == "swift"
              end,
            },
            "encoding",
            "fileformat",
            "filetype",
          },
        },
      })
    end,
  },
  {
    "zefei/vim-wintabs",
    event = "VeryLazy",
    init = function()
      -- <C-e> は winresizer の開始キー。<C-e>c にすると <C-e> が次の打鍵を待つので、別のキーにする
      vim.keymap.set("n", "<leader>q", "<Plug>(wintabs_close)", { desc = "Close wintab" })
      vim.keymap.set("n", "<C-k>", "<cmd>WintabsNext<CR>", { silent = true, desc = "Next wintab" })
      vim.keymap.set("n", "<C-j>", "<cmd>WintabsPrevious<CR>", { silent = true, desc = "Previous wintab" })
      vim.keymap.set("n", "gt", "<cmd>WintabsNext<CR>", { silent = true, desc = "Next wintab" })
      vim.keymap.set("n", "gT", "<cmd>WintabsPrevious<CR>", { silent = true, desc = "Previous wintab" })
    end,
  },
  {
    "zefei/vim-wintabs-powerline",
    event = "VeryLazy",
    dependencies = { "zefei/vim-wintabs" },
  },

  -- ファイルエクスプローラー
  {
    "stevearc/oil.nvim",
    cmd = "Oil",
    keys = {
      { "<leader>fe", "<CMD>Oil<CR>", desc = "Open file explorer" },
      { "-", "<CMD>Oil<CR>", desc = "Open parent directory" },
    },
    dependencies = { "nvim-tree/nvim-web-devicons" },
    opts = {
      default_file_explorer = true,
      delete_to_trash = true,
      view_options = {
        show_hidden = true,
      },
      keymaps = {
        ["q"] = "actions.close",
        ["<C-s>"] = false, -- 既存のキーマップと競合回避
        ["<C-v>"] = "actions.select_vsplit",
      },
    },
  },

  -- その他のUI関連
  {
    "j-hui/fidget.nvim",
    event = "LspAttach",
    config = true,
  },
  {
    "catgoose/nvim-colorizer.lua",
    ft = { "css", "html", "javascript", "typescript", "lua" },
    config = true,
  },

  -- Snacks.nvim (総合UIプラグイン)
  {
    "folke/snacks.nvim",
    priority = 1000,
    lazy = false,
    dependencies = {
      "echasnovski/mini.icons",
      "nvim-tree/nvim-web-devicons",
    },
    keys = {
      -- stylua: ignore start
      { "<leader>ff", function() Snacks.picker.files() end, desc = "Find files" },
      { "<leader>fg", function() Snacks.picker.grep() end, desc = "Live grep" },
      { "<leader>fb", function() Snacks.picker.buffers() end, desc = "Buffers" },
      { "<leader>fh", function() Snacks.picker.help() end, desc = "Help tags" },
      { [[<c-\>]], function() Snacks.terminal.toggle() end, mode = { "n", "t" }, desc = "Toggle terminal" },
      -- stylua: ignore end
    },
    config = function()
      local snacks = require("snacks")

      snacks.setup({
        bigfile = { enabled = true },
        dashboard = { enabled = true },
        explorer = { enabled = false },
        indent = { enabled = true },
        input = { enabled = true },
        notifier = {
          enabled = true,
          timeout = 3000,
        },
        picker = {
          enabled = true,
          sources = {
            -- Unity の .meta は対になるアセットと同じ名前で並び、候補を倍にする
            files = { exclude = { "*.meta" } },
            grep = { exclude = { "*.meta" } },
          },
          win = {
            input = {
              keys = {
                -- 入力欄では行頭まで消す / 字下げを戻す挿入モードの既定の動きを残す
                ["<c-u>"] = false,
                ["<c-d>"] = false,
              },
            },
          },
        },
        quickfile = { enabled = true },
        scope = { enabled = true },
        scroll = { enabled = true },
        statuscolumn = { enabled = true },
        terminal = {
          win = { position = "bottom", height = 20 },
        },
        words = { enabled = true },
        image = { enabled = true, backend = "wezterm", inline_images = true },
        styles = {
          notification = {},
        },
      })
    end,
  },
}
