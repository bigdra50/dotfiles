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

--- 今のファイルを隣のウィンドウへ移し、元のウィンドウには直前のタブを残す。隣が無ければ分割する
---@param dir "h"|"j"|"k"|"l"
---@param split string 隣が無いときに分割するコマンド
local function move_to_window(dir, split)
  local buf, from = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  vim.fn["wintabs#refresh_buflist"](0)
  local rest = vim.tbl_filter(function(b)
    return b ~= buf
  end, vim.w.wintabs_buflist)
  if #rest == 0 then
    vim.notify("No other file in this window", vim.log.levels.WARN)
    return
  end
  local previous = vim.fn.bufnr("#")

  local to = vim.fn.win_getid(vim.fn.winnr(dir))
  -- サイドバーやターミナルは移す先にしない
  if to == from or vim.bo[vim.api.nvim_win_get_buf(to)].buftype ~= "" then
    vim.cmd(split)
    to = vim.api.nvim_get_current_win()
    vim.w[to].wintabs_buflist = { buf }
  else
    vim.api.nvim_win_set_buf(to, buf)
  end
  -- wintabs#close は未保存のファイルで保存を確認してくる。移すだけなので、使わずにタブを切り替える
  vim.api.nvim_win_set_buf(from, vim.list_contains(rest, previous) and previous or rest[#rest])
  vim.w[from].wintabs_buflist = rest
  vim.api.nvim_set_current_win(to)
  vim.fn["wintabs#init"]()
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
      require("config.highlights").setup()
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
      for _, key in ipairs({
        { "h", "leftabove vsplit", "left" },
        { "j", "rightbelow split", "below" },
        { "k", "leftabove split", "above" },
        { "l", "rightbelow vsplit", "right" },
      }) do
        vim.keymap.set("n", "s" .. key[1], function()
          move_to_window(key[1], key[2])
        end, { desc = "Move file to the window " .. key[3] })
      end
    end,
  },
  {
    "zefei/vim-wintabs-powerline",
    event = "VeryLazy",
    dependencies = { "zefei/vim-wintabs" },
    config = function()
      -- 背景が透過だと、右端の矢印の背景に白を使う。透過に戻す
      for _, name in ipairs({ "ActiveSepEmpty", "InactiveSepEmpty", "ActiveSepEmptyNC", "InactiveSepEmptyNC" }) do
        local hl = vim.api.nvim_get_hl(0, { name = "Wintabs" .. name })
        hl.bg, hl.ctermbg = nil, nil
        vim.api.nvim_set_hl(0, "Wintabs" .. name, hl)
      end
    end,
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
      { "<leader>fk", function() Snacks.picker.keymaps() end, desc = "Keymaps" },
      { "<leader>?", function() require("config.help").toggle() end, desc = "How to use this buffer" },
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
        -- 有効にした時点でクエリをコンパイルし、ファイルの表示を待たせる。表示の後に下で有効にする
        indent = { enabled = false },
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
        -- 本文の前にクエリのコンパイルを済ませるので使わない。色付けは config/treesitter.lua が本文の後に始める
        quickfile = { enabled = false },
        scope = { enabled = true },
        -- 使わない。normal! で画面を動かすので、補完で確定した仮の文字の選択中に重なると、その操作が文字として入る
        scroll = { enabled = false },
        statuscolumn = { enabled = true, right = { "git", "fold" }, folds = { open = true } },
        terminal = {
          win = { position = "bottom", height = 20 },
        },
        words = { enabled = true },
        image = { enabled = true, backend = "wezterm", inline_images = true },
        styles = {
          notification = {},
        },
      })
      vim.api.nvim_create_autocmd("BufReadPost", {
        once = true,
        callback = function()
          vim.schedule(snacks.indent.enable)
        end,
      })
    end,
  },
}
