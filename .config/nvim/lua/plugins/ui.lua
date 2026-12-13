--- file が作業フォルダーの中なら作業フォルダー、外ならそのファイルのプロジェクトのルート
local function root_of(file)
  local cwd = vim.fn.getcwd()
  if vim.fs.relpath(cwd, file) then
    return cwd
  end
  return vim.fs.root(file, { ".git", "package.xml" }) or vim.fs.dirname(file)
end

--- 開いているファイル、最近のファイル、作業フォルダー、編集中のファイルのプロジェクトをまとめて検索する
local function find_files_smart()
  local dirs = { vim.fn.getcwd() }
  local file = vim.bo.buftype == "" and vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0))
  if file and root_of(file) ~= dirs[1] then
    table.insert(dirs, root_of(file))
  end
  Snacks.picker.smart({
    multi = { "buffers", "recent", { source = "files", dirs = dirs } },
    matcher = { smartcase = false },
  })
end

--- サイドバーを開き、編集中のファイルへカーソルを移す
local function reveal_in_explorer()
  local explorer = Snacks.picker.get({ source = "explorer" })[1]
  -- サイドバーの中で押したときは、隣で開いているファイルを対象にする
  local buf = explorer and explorer:is_focused() and vim.api.nvim_win_get_buf(explorer.main) or 0
  local file = vim.bo[buf].buftype == "" and vim.uv.fs_realpath(vim.api.nvim_buf_get_name(buf))
  if not file then
    vim.notify("No file to reveal", vim.log.levels.WARN)
    return
  end

  -- 作業フォルダーの外のファイルでは、Snacks は共通の親（"/" のこともある）まで上がる。プロジェクトのルートを出す
  local root = root_of(file)

  local function reveal()
    Snacks.explorer.reveal({ file = file })
  end
  if not explorer then
    Snacks.explorer({ cwd = root, on_show = reveal })
    return
  end
  if not vim.fs.relpath(explorer:cwd(), file) then
    explorer:set_cwd(root)
  end
  reveal()
  explorer:focus("list")
end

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
      { "<leader><leader>", find_files_smart, desc = "Find files (open, recent, project)" },
      { "<leader>ff", function() Snacks.picker.files() end, desc = "Find files" },
      { "<leader>fg", function() Snacks.picker.grep() end, desc = "Live grep" },
      { "<leader>fb", function() Snacks.picker.buffers() end, desc = "Buffers" },
      { "<leader>fh", function() Snacks.picker.help() end, desc = "Help tags" },
      { "<leader>fe", function() Snacks.explorer() end, desc = "Toggle file explorer sidebar" },
      { "<leader>fr", reveal_in_explorer, desc = "Reveal current file in sidebar" },
      { [[<c-\>]], function() Snacks.terminal.toggle() end, mode = { "n", "t" }, desc = "Toggle terminal" },
      -- stylua: ignore end
    },
    config = function()
      local snacks = require("snacks")

      snacks.setup({
        bigfile = { enabled = true },
        dashboard = { enabled = true },
        -- ディレクトリを開いたときの表示は Oil に任せる
        explorer = { replace_netrw = false },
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
            -- 既定の smartcase では、CmakeLists.txt と打つと CMakeLists.txt が候補から外れる
            files = { exclude = { "*.meta" }, matcher = { smartcase = false } },
            grep = { exclude = { "*.meta" } },
            explorer = {
              hidden = true,
              layout = { layout = { width = 30, min_width = 30 } },
            },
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
