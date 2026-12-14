-- 挿入モードの補完のキーの性質を確かめる。実行: nvim -l scripts/nvim-keys-test.lua
--
-- 性質
--   K1 候補が出ているとき、Tab は選んだ候補を確定する。選んでいなければ先頭を確定する
--   K2 候補が出ていないとき、Tab は 1 段字下げし、S-Tab は 1 段戻す
--   K3 スニペットの入力中、候補を自分で選んでいなければ、Tab は次の欄、S-Tab は前の欄へ移る
--   K4 コードの中では、先頭の候補が最初から選ばれていて、Enter で確定する
--   K5 C-n と C-p は、候補が出ていなければ出し、出ていれば次と前の候補を選ぶ
--   K6 C-e は候補を閉じ、入力した文字へ戻す
--   K7 数字だけを入力したとき、候補は C-n を押すまで出ない
--   K8 入力した単語と選んだ候補の名前が同じなら、Enter は 1 回で改行する
--   K9 文章（Markdown など）とコメントの中では、候補を自分で選んでいなければ、Enter は改行する
--
-- 前提: プラグインは導入済み。候補は、開いているバッファの単語から出る
local WAIT_MS = 5000

local tmp = assert(vim.uv.fs_realpath(vim.fs.dirname(vim.fn.tempname())))
local chan = vim.fn.jobstart({
  vim.v.progpath,
  "--embed",
  "-n",
  "-i",
  "NONE",
  "--cmd",
  "let g:auto_session_enabled = v:false",
  tmp .. "/keys.conf", -- 言語サーバーもパーサーも無い filetype
}, {
  rpc = true,
  env = {
    -- blink.cmp は確定した候補の頻度を記録する。普段の記録に書き込まない
    XDG_STATE_HOME = tmp .. "/state",
    MISE_STATE_DIR = vim.env.MISE_STATE_DIR or (vim.env.XDG_STATE_HOME or vim.fn.expand("~/.local/state")) .. "/mise",
  },
})

local function req(...)
  return vim.rpcrequest(chan, ...)
end

local function lua(code, ...)
  return req("nvim_exec_lua", code, { ... })
end

local function menu()
  return lua([[return package.loaded["blink.cmp"] ~= nil and require("blink.cmp").is_menu_visible()]])
end

--- 候補が出る（消える）まで待つ
local function wait_menu(want)
  assert(
    vim.wait(WAIT_MS, function()
      return menu() == want
    end, 20),
    "menu visible is not " .. tostring(want)
  )
  vim.wait(150) -- 候補の並びが決まるまで
end

local function input(keys)
  req("nvim_input", keys)
  vim.wait(150)
end

-- テストの中で使う操作
local items = {} -- 出ている候補の名前。同点の候補の並びは決まっていない
local OPEN = function()
  wait_menu(true)
  items = lua([[return vim.tbl_map(function(item) return item.label end, require("blink.cmp").get_items())]])
end
local CLOSED = function()
  wait_menu(false)
end
local SNIPPET = function()
  lua([[vim.snippet.expand("f(${1:a}, ${2:b})$0")]])
  vim.wait(150)
end

---@type { [1]: string, [2]: (string|fun())[], [3]: string[], ft?: string }[] 名前、操作、期待する行（$1 と $2 は 1 番目と 2 番目の候補）、filetype
local CASES = {
  { "K1 Tab accepts the first item", { "ban", OPEN, "<Tab>", CLOSED }, { "$1" } },
  { "K1 Tab accepts the selected item", { "ban", OPEN, "<C-n>", "<Tab>", CLOSED }, { "$2" } },
  { "K1 Tab accepts the first item in prose", { "ban", OPEN, "<Tab>", CLOSED }, { "$1" }, ft = "markdown" },
  { "K2 Tab indents", { "<Tab>", "<Tab>", "x" }, { "    x" } },
  { "K2 S-Tab unindents", { "<Tab>", "<Tab>", "<S-Tab>", "x" }, { "  x" } },
  { "K3 Tab jumps forward", { SNIPPET, "<Tab>", "X" }, { "f(a, X)" } },
  { "K3 Tab jumps forward over the menu", { SNIPPET, "ban", OPEN, "<Tab>", "X" }, { "f(ban, X)" } },
  { "K3 S-Tab jumps backward", { SNIPPET, "<Tab>", "<S-Tab>", "X" }, { "f(X, b)" } },
  { "K3 Tab accepts the selected item", { SNIPPET, "ban", OPEN, "<C-n>", "<Tab>", CLOSED }, { "f($1, b)" } },
  { "K4 Enter accepts the first item", { "ban", OPEN, "<CR>", CLOSED }, { "$1" } },
  { "K4 Enter accepts the selected item", { "ban", OPEN, "<C-n>", "<CR>", CLOSED }, { "$2" } },
  { "K5 C-n opens the menu", { "<C-n>", OPEN }, { "" } },
  { "K5 C-p opens the menu", { "<C-p>", OPEN }, { "" } },
  { "K5 C-p selects the previous item", { "ban", OPEN, "<C-n>", "<C-p>", "<CR>", CLOSED }, { "$1" } },
  { "K6 C-e restores the typed text", { "ban", OPEN, "<C-n>", "<C-e>", CLOSED }, { "ban" } },
  { "K7 Tab indents after a number", { "16", "<Tab>", "x" }, { "16  x" } },
  { "K7 C-n opens the menu after a number", { "16", "<C-n>", OPEN }, { "16" } },
  { "K8 Enter breaks the line after a whole word", { "bandana", OPEN, "<CR>", "x" }, { "bandana", "x" } },
  { "K9 Enter breaks the line in prose", { "ban", OPEN, "<CR>", "x" }, { "ban", "x" }, ft = "markdown" },
  { "K9 Enter breaks the line in Japanese prose", { "設定", OPEN, "<CR>", "x" }, { "設定", "x" }, ft = "markdown" },
  {
    "K9 Enter accepts the selected item in prose",
    { "ban", OPEN, "<C-n>", "<CR>", CLOSED },
    { "$1" },
    ft = "markdown",
  },
  { "K9 Enter breaks the line in a comment", { "-- 設定", OPEN, "<CR>", "x" }, { "-- 設定", "-- x" }, ft = "lua" },
  {
    "K9 Enter accepts the first item outside comments",
    { "ban", OPEN, "<CR>", CLOSED },
    { "$1" },
    ft = "lua",
  },
}

req("nvim_ui_attach", 120, 40, { rgb = true })
vim.wait(1500)
lua([[
  require("lazy").load({ plugins = { "blink.cmp" } })
  require("blink.cmp.config").fuzzy.frecency.enabled = false -- 前の例で確定した候補が、先頭に来ないようにする
]])

local failed = 0
for _, case in ipairs(CASES) do
  local name, steps, want = unpack(case)
  local ok, err = pcall(function()
    input("<Esc>")
    lua(
      [[
      vim.snippet.stop()
      vim.bo.filetype = ...
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "-- banana_split bandana utf16 設定ファイル", "" })
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
    ]],
      case.ft or "conf"
    )
    input("i")
    wait_menu(false)
    for _, step in ipairs(steps) do
      if type(step) == "function" then
        step()
      else
        input(step)
      end
    end
    want = vim.tbl_map(function(line)
      return (line:gsub("%$(%d)", function(n)
        return items[tonumber(n)]
      end))
    end, want)
    local got = req("nvim_buf_get_lines", 0, 1, -1, false)
    assert(vim.deep_equal(got, want), ("expected %s, got %s"):format(vim.inspect(want), vim.inspect(got)))
  end)
  if not ok then
    failed = failed + 1
    io.write(("FAIL %s: %s\n"):format(name, err))
  end
end

vim.fn.jobstop(chan)
io.write(("%d passed, %d failed\n"):format(#CASES - failed, failed))
os.exit(failed == 0 and 0 or 1)
