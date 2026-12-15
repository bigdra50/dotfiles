-- Node.js と Perl の remote plugin は使っていない。checkhealth の警告と起動時の探索を省く
vim.g.loaded_node_provider = 0
vim.g.loaded_perl_provider = 0

-- Mason で入れたツールを PATH の先頭に置く。mason.nvim を起動時に読み込まずに済ませる
vim.env.PATH = vim.fs.joinpath(vim.fn.stdpath("data"), "mason", "bin")
  .. (vim.fn.has("win32") == 1 and ";" or ":")
  .. vim.env.PATH

vim.scriptencoding = "utf-8"
vim.opt.encoding = "utf-8"
vim.opt.fileencoding = "utf-8"
vim.opt.number = true
vim.opt.mouse = "a"
vim.opt.title = true
vim.opt.autoread = true
vim.opt.cursorline = true
vim.opt.virtualedit = "onemore"
vim.opt.visualbell = true
vim.opt.showmatch = true
vim.opt.display = "lastline"
vim.opt.wildmode = { "list:longest" }
vim.opt.autoindent = true
vim.opt.formatoptions:append("/") -- 文の後ろの // コメントでは、o で次の行に // を入れない
vim.opt.smartindent = true
vim.opt.breakindent = true
vim.opt.hlsearch = true
vim.opt.backup = false
vim.opt.showcmd = true
vim.opt.cmdheight = 1
vim.opt.shortmess:append("I") -- 起動メッセージを短縮
vim.opt.expandtab = true
vim.opt.scrolloff = 10
vim.opt.laststatus = 3
--vim.opt.shell = 'zsh'
vim.opt.inccommand = "split"
vim.opt.ignorecase = true
vim.opt.smartcase = true
vim.opt.incsearch = true
vim.opt.wrapscan = true
vim.opt.smarttab = true
vim.opt.shiftwidth = 2
vim.opt.tabstop = 2
vim.opt.wrap = false
vim.opt.helplang = { "ja", "en" }
vim.opt.updatetime = 300
vim.opt.showtabline = 2
vim.opt.clipboard = "unnamedplus"
vim.opt.termguicolors = true
vim.opt.winblend = 0
vim.opt.signcolumn = "yes"
vim.opt.hidden = true
vim.opt.swapfile = false
vim.opt.pumblend = 0
vim.opt.winborder = "rounded" -- 枠を指定しない窓（本体のホバーなど）にも枠を付ける

-- 補完メニューの設定
vim.opt.pumheight = 15 -- 補完メニューの最大高さ
vim.opt.pumwidth = 30 -- 補完メニューの最小幅
vim.opt.completeopt = { "menu", "menuone", "noselect" }

-- 不可視文字を非表示(colorscheme用)
vim.opt.list = false

-- auto-session設定
vim.o.sessionoptions = "blank,buffers,curdir,folds,help,tabpages,winsize,winpos,terminal,localoptions"

-- 行番号は絶対の番号だけを出す。localoptions は窓の relativenumber も保存するので、
-- 相対の行番号で保存したセッションを開いたときに戻す
vim.api.nvim_create_autocmd("SessionLoadPost", {
  group = vim.api.nvim_create_augroup("SessionRelativeNumber", { clear = true }),
  callback = function()
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      vim.wo[win].relativenumber = false
    end
  end,
})

-- Leader Key
vim.g.mapleader = " "

-- Razor/Blazor ファイルタイプ
vim.filetype.add({
  extension = {
    razor = "razor",
    cshtml = "razor",
  },
})

-- キーマップのタイムアウト設定
vim.opt.timeout = true
vim.opt.timeoutlen = 300 -- リーダーキーのタイムアウト（ミリ秒）
vim.opt.ttimeoutlen = 10 -- キーコードのタイムアウト

local keymap = vim.keymap

-- キーバインド
-- 画面分割
keymap.set("n", "ss", ":split<Return><C-w>w", { silent = true, desc = "Split window" })
keymap.set("n", "sv", ":vsplit<Return><C-w>w", { silent = true, desc = "Split window vertically" })
-- アクティブウィンドウの移動
--keymap.set('', 'sh', '<C-w>h')
--keymap.set('', 'sk', '<C-w>k')
--keymap.set('', 'sj', '<C-w>j')
--keymap.set('', 'sl', '<C-w>l')

-- Emacs like keybinding
keymap.set("i", "<C-f>", "<Right>", { desc = "Move cursor right" })

-- jjでEscする
keymap.set("i", "jj", "<Esc>", { desc = "Leave insert mode" })

-- 設定ファイルを開く
keymap.set("n", "<F1>", ":edit $MYVIMRC<CR>", { desc = "Open init.lua" })

-- 折り返し時に表示行単位で移動
keymap.set("n", "j", "gj", { desc = "Down by display line" })
keymap.set("n", "k", "gk", { desc = "Up by display line" })
-- Yを行末までのヤンクに
keymap.set("n", "Y", "y$", { desc = "Yank to end of line" })
-- ESC連打でハイライト解除
keymap.set("n", "<Esc><Esc>", ":nohlsearch<CR>", { silent = true, desc = "Clear search highlight" })

-- ヤンク時ハイライト
vim.api.nvim_create_autocmd("TextYankPost", {
  callback = function()
    vim.highlight.on_yank({ timeout = 500 })
  end,
})

-- Autocmd設定
local autocmd = require("utils.autocmd")
autocmd.common.setup_diagnostic_float()
autocmd.common.setup_external_file_reload()
