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
--   K8 入力した単語と選んだ候補の名前が同じで、確定しても import が加わらないなら、Enter は 1 回で改行する
--   K9 文章（Markdown など）とコメントの中では、候補を自分で選んでいなければ、Enter は改行する。閉じていないコメントも含む
--   K10 入力した単語と選んだ候補の名前が同じでも、確定すると import が加わるなら、Enter は確定する。
--       C と C++ では改行する。include の追加は Tab で確定する
--   K12 入力した単語と同じ名前のスニペットがあり、選んだ候補が確定しても何も変わらないものなら、Tab はスニペットを展開する
--   K11 画面の下端でスニペットを確定しても、仮の文字は選択されたまま残り、ほかの文字は入らない
--   K14 単語の途中が一致しただけのバッファの単語は、自分で選んでいなければ、Enter では確定しない
--   K13 スニペットの同じ番号の欄は、1 文字だけ打って Tab か Esc を押しても、同じ文字になる
--
-- 前提: プラグインと、K9 の言語のパーサーは導入済み。候補は、開いているバッファの単語と、プロセス内の模擬サーバーから出る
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

local MIRROR = function()
  lua([[vim.snippet.expand("for (${1:i} = 0; $1 < ${2:n}; $1++)$0")]])
  vim.wait(300)
end

local SPLIT = "-- banana_split lemon_split"

---@type { [1]: string, [2]: (string|fun())[], [3]: string[], ft?: string, head?: string, leader?: true, server?: string, item?: table }[] 名前、操作、期待する行（$1 と $2 は 1 番目と 2 番目の候補）、filetype、1 行目、行頭の空白と * を比べないか、模擬サーバーの名前と候補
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
  { "K13 Tab after one character", { MIRROR, "j", "<Tab>", "m" }, { "for (j = 0; j < m; j++)" } },
  { "K13 Tab at once", { MIRROR, "j<Tab>", "m" }, { "for (j = 0; j < m; j++)" } },
  { "K13 Tab after two characters", { MIRROR, "j", "k", "<Tab>", "m" }, { "for (jk = 0; jk < m; jk++)" } },
  {
    "K13 S-Tab after one character",
    { MIRROR, "<Tab>", "m", "<S-Tab>", "j", "<S-Tab>", "x" },
    { "for (jx = 0; jx < m; jx++)" },
  },
  { "K13 Esc after one character", { MIRROR, "j", "<Esc>" }, { "for (j = 0; j < n; j++)" } },
  { "K4 Enter accepts the first item", { "ban", OPEN, "<CR>", CLOSED }, { "$1" } },
  { "K4 Enter accepts the selected item", { "ban", OPEN, "<C-n>", "<CR>", CLOSED }, { "$2" } },
  { "K14 Enter after a part of a word", { "split", OPEN, "<CR>", "x" }, { "split", "x" }, head = SPLIT },
  { "K14 Tab after a part of a word", { "split", OPEN, "<Tab>", CLOSED }, { "$1" }, head = SPLIT },
  { "K14 Enter accepts the selected item", { "split", OPEN, "<C-n>", "<CR>", CLOSED }, { "$2" }, head = SPLIT },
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
  { "K9 Enter breaks the line in a comment", { "-- 設定", OPEN, "<CR>", "x" }, { "-- 設定", "x" }, ft = "lua" },
  {
    "K9 Enter accepts the first item outside comments",
    { "ban", OPEN, "<CR>", CLOSED },
    { "$1" },
    ft = "lua",
  },
}

-- 閉じていないブロックコメントを、パーサーはコメントとして扱わない
for _, ft in ipairs({ "c", "cpp", "cs", "typescript", "go", "css", "hlsl" }) do
  for _, case in ipairs({
    { "an open comment", { "/* ban", OPEN, "<CR>", "x" }, { "/* ban", "x" } },
    { "an open doc comment", { "/** ban", OPEN, "<CR>", "x" }, { "/** ban", "x" } },
    { "the second line of an open comment", { "/* a<CR>ban", OPEN, "<CR>", "x" }, { "/* a", "ban", "x" } },
    {
      "an open comment in a block",
      { "/* ban", OPEN, "<CR>", "x" },
      { "/* ban", "x" },
      head = "struct A { // banana_split bandana",
    },
    { "after a closed comment", { "/* a */ ban", OPEN, "<CR>", CLOSED }, { "/* a */ $1" } },
    { "after a string", { 's = "/*"; ban', OPEN, "<CR>", CLOSED }, { 's = "/*"; $1' } },
    { "after a line comment", { "ban", OPEN, "<CR>", CLOSED }, { "$1" }, head = "// src/* banana_split bandana" },
  }) do
    -- CSS には行コメントが無く、文の形も違う
    if ft ~= "css" or case[1]:find("open") or case[1]:find("closed") then
      table.insert(CASES, {
        ("K9 %s: Enter in %s"):format(ft, case[1]),
        case[2],
        case[3],
        ft = ft,
        leader = true,
        head = case.head or "/* banana_split bandana */",
      })
    end
  end
end
table.insert(CASES, {
  "K9 sh: Enter after a glob",
  { "ls /tmp/*<CR>ban", OPEN, "<CR>", CLOSED },
  { "ls /tmp/*", "$1" },
  ft = "sh",
  head = "# banana_split bandana",
})

local FOR = { "for (int i = 0; i < length; i++)", "{", "    ", "}" }
local KEYWORD = { label = "for", insertText = "for", kind = 14 }
for _, case in ipairs({
  { "Tab expands the snippet of a keyword", { "for", OPEN, "<Tab>", CLOSED }, FOR, item = KEYWORD },
  { "Enter breaks the line after a keyword", { "for", OPEN, "<CR>", "x" }, { "for", "x" }, item = KEYWORD },
  { "Tab completes a part of a keyword", { "fo", OPEN, "<Tab>", CLOSED }, { "for" }, item = KEYWORD },
  {
    "Tab accepts an item that changes the text",
    { "for", OPEN, "<Tab>", CLOSED },
    { "for_each" },
    item = { label = "for", insertText = "for_each", kind = 14 },
  },
  {
    "Tab accepts a function",
    { "for", OPEN, "<Tab>", CLOSED },
    { "for()" },
    item = { label = "for", insertText = "for", kind = 3 },
  },
}) do
  table.insert(
    CASES,
    { "K12 " .. case[1], case[2], case[3], ft = "cs", head = "", server = "roslyn", item = case.item }
  )
end

-- 各サーバーが実際に返した候補から、判定に使う欄を抜き出したもの。import = true は、確定すると import が加わる
for _, case in ipairs({
  { "gopls", import = true, { additionalTextEdits = true } },
  { "gopls", { detail = "func(key string) string" } },
  { "clangd", import = true, ft = "cpp", { additionalTextEdits = true, label = "•Widget", filterText = "Widget" } },
  { "clangd", { label = " Widget", filterText = "Widget", labelDetails = vim.empty_dict() } },
  { "basedpyright", import = true, { additionalTextEdits = true, labelDetails = { description = "pkg.geo" } } },
  { "basedpyright", {} },
  {
    "rust-analyzer",
    import = true,
    { labelDetails = { detail = "(use a::Widget)", description = "Widget<{unknown}>" }, data = "resolve" },
  },
  { "rust-analyzer", { labelDetails = { description = "Widget" } } },
  { "tsc", import = true, { labelDetails = { description = "./geo" }, data = "resolve" } },
  { "tsc", {} },
  { "vtsls", import = true, { labelDetails = { description = "./geo" }, data = "resolve" } },
  { "vtsls", { labelDetails = vim.empty_dict() } },
  { "roslyn", import = true, { labelDetails = { description = "System.Text" }, data = "resolve" } },
  { "roslyn", {} },
  { "unknown", { labelDetails = { description = "Widget" } } },
}) do
  local server, item = case[1], case[2]
  table.insert(CASES, {
    ("%s %s: Enter after a whole word"):format(case.import and "K10" or "K8", server),
    { "Widget", OPEN, "<CR>", "x" },
    case.import and not case.ft and { "import Widget", "Widgetx" } or { "Widget", "x" },
    ft = case.ft,
    leader = case.ft and true,
    server = server,
    item = item,
  })
end
table.insert(CASES, {
  "K10 clangd: Tab after a whole word adds the include",
  { "Widget", OPEN, "<Tab>", CLOSED, "x" },
  { "import Widget", "Widgetx" },
  ft = "cpp",
  server = "clangd",
  item = { additionalTextEdits = true, label = "•Widget", filterText = "Widget" },
})

lua([[
  package.loaded["mason-tool-installer"] = { run_on_start = function() end } -- ツールを入れ始めないようにする
  package.loaded["config.csharpier"] = { warm = function() end, formatter = {} } -- 整形のプロセスを常駐させない
  vim.lsp.enable = function() end -- 本物のサーバーを使わない
]])
req("nvim_ui_attach", 120, 40, { rgb = true })
vim.wait(1500)
lua([[
  require("lazy").load({ plugins = { "blink.cmp" } })
  require("blink.cmp.config").fuzzy.frecency.enabled = false -- 前の例で確定した候補が、先頭に来ないようにする

  local client
  --- item を 1 つだけ返すサーバーを付ける。name が nil なら外すだけ
  function _G.serve(name, item)
    if client then
      vim.lsp.get_client_by_id(client):stop(true)
      client = nil
    end
    if not name then
      return
    end
    local edits = { { range = { start = { line = 1, character = 0 }, ["end"] = { line = 1, character = 0 } }, newText = "import Widget\n" } }
    item = vim.tbl_extend("keep", item, { label = "Widget", insertText = "Widget" })
    item.additionalTextEdits = item.additionalTextEdits and edits
    local handlers = {
      initialize = function()
        return { capabilities = { completionProvider = { resolveProvider = true } } }
      end,
      ["textDocument/completion"] = function()
        return { isIncomplete = false, items = { item } }
      end,
      ["completionItem/resolve"] = function(params)
        params.additionalTextEdits = params.data == "resolve" and edits or params.additionalTextEdits
        return params
      end,
    }
    client = vim.lsp.start({
      name = name,
      cmd = function(dispatchers)
        return {
          request = function(method, params, callback)
            vim.schedule(function()
              callback(nil, handlers[method] and handlers[method](params) or nil)
            end)
            return true, 1
          end,
          notify = function() return true end,
          is_closing = function() return false end,
          terminate = function() dispatchers.on_exit(0, 15) end,
        }
      end,
    })
  end
]])

local function wait_server()
  return vim.wait(WAIT_MS, function()
    return lua([[return #vim.lsp.get_clients({ bufnr = 0, method = "textDocument/completion" })]]) > 0
  end, 20)
end

local failed = 0
for _, case in ipairs(CASES) do
  local name, steps, want = unpack(case)
  local ok, err = pcall(function()
    input("<Esc>")
    lua(
      [[
      vim.snippet.stop()
      local ft, head = ...
      vim.bo.filetype = ft
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { head, "" })
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
    ]],
      case.ft or "conf",
      case.head or "-- banana_split bandana utf16 設定ファイル"
    )
    lua("serve(...)", case.server, case.item)
    assert(not case.server or wait_server(), "no server")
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
    if case.leader then
      got = vim.tbl_map(function(line)
        return (line:gsub("^%s*%*?%s*", ""))
      end, got)
    end
    assert(vim.deep_equal(got, want), ("expected %s, got %s"):format(vim.inspect(want), vim.inspect(got)))
  end)
  if not ok then
    failed = failed + 1
    io.write(("FAIL %s: %s\n"):format(name, err))
  end
end

-- 滑らかにスクロールするプラグインは、normal! で画面を動かす。仮の文字の選択中に重なると、その操作が文字として入る。
-- 確定は内部で挿入モードを一度抜ける。そのとき、隠れていた診断の行が出て画面が動く
local corrupted = {}
for lines = 2, 5 do
  input("<Esc>")
  lua([[
    vim.snippet.stop()
    vim.cmd("enew!")
    vim.bo.filetype = "conf"
    vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.fn["repeat"]({ "x" }, 60))
    vim.api.nvim_win_set_cursor(0, { 59, 0 })
  ]])
  lua("serve(...)", "clangd", { insertText = "Widget<${1:typename T}>", insertTextFormat = 2 })
  assert(wait_server(), "no server")
  vim.wait(500) -- カーソルの移動によるスクロールが終わるまで
  input("o" .. ("1<CR>"):rep(lines) .. "Widge")
  wait_menu(true)
  lua([[
    local row = vim.fn.line(".") - 1
    vim.diagnostic.set(vim.api.nvim_create_namespace("k11"), vim.api.nvim_get_current_buf(), {
      { lnum = row, col = 0, message = "first", severity = vim.diagnostic.severity.ERROR },
      { lnum = row, col = 1, message = "second", severity = vim.diagnostic.severity.ERROR },
    })
  ]])
  input("<CR>")
  vim.wait(500)
  local line, mode = req("nvim_get_current_line"), req("nvim_get_mode").mode
  if line ~= "Widget<typename T>" or mode ~= "s" then
    table.insert(corrupted, ("%d lines: %s [%s]"):format(lines, line, mode))
  end
end
if #corrupted > 0 then
  failed = failed + 1
  io.write("FAIL K11 snippet at the bottom: " .. table.concat(corrupted, ", ") .. "\n")
end

vim.fn.jobstop(chan)
io.write(("%d passed, %d failed\n"):format(#CASES + 1 - failed, failed))
os.exit(failed == 0 and 0 or 1)
