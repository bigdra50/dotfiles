-- キーと、後から届く応答の順番を決めて、本物の nvim で結果を確かめる。実行: nvim -l scripts/nvim-race-test.lua
--
-- formal/tla/InsertKeys.tla の前提（A）と性質（R）に対応する。どの順番でも成り立つことは formal/check.sh が調べ、
-- ここでは、その反例の手順を 1 つずつ再生する
--   A1 予約した処理は、未処理のキーがある間は走らない
--   A2 候補の一覧は、未処理のキーが無くなった時点の行から作り直される
--   A3 割り当てが返した <Cmd> は、未処理のキーより先に走る。その中で vim.wait を待つ間も、キーは処理されない
--   R1 確定で置き換わるのは、候補を作ったときの単語だけ
--   R2 確定は、後から打った文字を消さず、Enter と Tab を無かったことにしない
--   R3 C と C++ では、名前を打ち終えた直後の Enter は、言語サーバーの準備と応答に依らず改行する。
--      ほかの言語では、確定すると import も加わる候補だけを確定してよい
--   R4 自動で入る ; は、問い合わせた呼び出しの直後にだけ付く
--   R5 応答の編集は、打った文字を消さない
--
-- 1 つの文字列は、まとめて届いたキーを表す。応答は、手順に書いた所でだけ返る。
local WAIT_MS = 5000

local tmp = assert(vim.uv.fs_realpath(vim.fs.dirname(vim.fn.tempname())))
vim.fn.writefile({ "BasedOnStyle: LLVM" }, tmp .. "/.clang-format")
local chan = vim.fn.jobstart({
  vim.v.progpath,
  "--embed",
  "-n",
  "-i",
  "NONE",
  "--cmd",
  "let g:auto_session_enabled = v:false",
  tmp .. "/race.conf",
}, {
  rpc = true,
  env = {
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

local function wait_for(what, code, ...)
  local args = { ... }
  assert(
    vim.wait(WAIT_MS, function()
      return lua(code, unpack(args))
    end, 5),
    "timed out: " .. what
  )
end

--- 届いたキーと、それが予約した処理が終わるまで待つ
local function settle()
  for _ = 1, 4 do
    lua([[_G.settled = false vim.defer_fn(function() _G.settled = true end, 10)]])
    wait_for("settle", "return _G.settled")
  end
end

lua([[
  package.loaded["mason-tool-installer"] = { run_on_start = function() end }
  package.loaded["config.csharpier"] = { warm = function() end, formatter = {} }
  vim.lsp.enable = function() end -- 本物のサーバーを使わない
]])
req("nvim_ui_attach", 120, 40, { rgb = true })
vim.wait(1500)
lua([[
  require("lazy").load({ plugins = { "blink.cmp" } })
  local config = require("blink.cmp.config")
  config.fuzzy.frecency.enabled = false
  config.completion.accept.resolve_timeout_ms = 60000 -- 時間切れではなく、手順に書いた応答で進める

  local id
  --- 問い合わせを溜めておくサーバーを付ける
  function _G.serve(name, resolves)
    if id then
      vim.lsp.get_client_by_id(id):stop(true)
    end
    _G.held = {}
    local capabilities = {
      completionProvider = { resolveProvider = resolves, triggerCharacters = { ".", ">", ":", "<" } },
      documentOnTypeFormattingProvider = { firstTriggerCharacter = "\n" },
      positionEncoding = "utf-8",
      signatureHelpProvider = vim.empty_dict(),
    }
    id = vim.lsp.start({
      name = name,
      cmd = function(dispatchers)
        local count = 0
        return {
          request = function(method, params, callback)
            count = count + 1
            if method == "initialize" or method == "shutdown" then
              vim.schedule(function() callback(nil, method == "initialize" and { capabilities = capabilities } or nil) end)
            else
              table.insert(_G.held, { method = method, params = params, callback = callback })
            end
            return true, count
          end,
          notify = function() return true end,
          is_closing = function() return false end,
          terminate = function() dispatchers.on_exit(0, 15) end,
        }
      end,
    })
  end

  function _G.holds(method)
    return vim.iter(_G.held):any(function(one) return one.method == method end)
  end

  --- 溜めた method の問い合わせのすべてに、同じ応答を返す
  function _G.answer(method, result)
    local held = _G.held
    _G.held = {}
    for _, one in ipairs(held) do
      if one.method == method then
        one.callback(nil, result)
      else
        table.insert(_G.held, one)
      end
    end
  end
]])

-- 手順に使う操作

--- method の問い合わせが届くのを待って、応答を返す
local function answer(method, result)
  return function()
    wait_for(method, "return _G.holds(...)", method)
    lua("_G.answer(...)", method, result)
    settle()
  end
end

--- 1 文字ずつ打ち、そのたびに item を候補として返す
local function type_name(name, item)
  return function()
    for ch in name:gmatch(".") do
      req("nvim_input", ch)
      settle()
      if item then
        local row, col = unpack(req("nvim_win_get_cursor", 0))
        local from = col - #req("nvim_get_current_line"):sub(1, col):match("[%w_.]*$")
        local range = { start = { line = row - 1, character = from }, ["end"] = { line = row - 1, character = col } }
        local one = vim.tbl_extend("error", item, { textEdit = { newText = item.insertText, range = range } })
        answer("textDocument/completion", { isIncomplete = true, items = { one } })()
      end
    end
    settle()
  end
end

local function menu(label)
  return function()
    wait_for(
      "menu with " .. label,
      [[
      local cmp = require("blink.cmp")
      local item = cmp.get_selected_item()
      return cmp.is_menu_visible() and item ~= nil and vim.trim(item.label) == ...
    ]],
      label
    )
  end
end

local KIND = vim.lsp.protocol.CompletionItemKind
local WIDGET = { label = "Widget", filterText = "Widget", insertText = "Widget", kind = KIND.Class }
local NODE = { label = " Node", filterText = "Node", insertText = "Node", kind = KIND.Class }
local zero = { line = 0, character = 0 }
local NODE_IMPORT = vim.tbl_extend("force", NODE, {
  label = "•Node",
  additionalTextEdits = { { newText = "#include <rclcpp/node.hpp>\n", range = { start = zero, ["end"] = zero } } },
})
local HEADER = { label = " string.hpp>", filterText = "string.hpp>", insertText = "string.hpp>", kind = KIND.File }
local PUBLISH = {
  label = " publish(…)",
  filterText = "publish",
  insertText = "publish()",
  kind = KIND.Function,
  detail = "[2 overloads]",
}
local VOID = { signatures = { { label = "publish(int x) -> void" } } }

local RESOLVE, SIGNATURE, FORMAT =
  "completionItem/resolve", "textDocument/signatureHelp", "textDocument/onTypeFormatting"
local CLASS = "class LampNode : public rclcpp::"
local WORDS = { "# Widget", "" }
local BODY = { "void f() {", "  ", "}" }

local function accept_publish()
  type_name("publish", PUBLISH)()
  req("nvim_input", "<Tab>")
  settle()
end

--- 2 行目の前の空白を直す編集
local TRIM =
  { { newText = "a = 1;", range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 5 } } } }

---@type { [1]: string, [2]: string[], [3]: (string|fun())[], [4]: string[]|string, ft?: string, row?: integer, resolves?: true }[] 名前、打つ前の行、手順、期待する行（文字列なら、打つ行の先頭）、filetype、打つ行、確定のときに resolve を求めるか
local CASES = {
  {
    "R1 letter while resolving after Tab",
    { "" },
    { type_name("Wid", WIDGET), menu("Widget"), "<Tab>", "x", answer(RESOLVE) },
    { "Widgetx" },
    ft = "cpp",
    resolves = true,
  },
  {
    "R1 letter while resolving after Enter",
    { "" },
    { type_name("Wid", WIDGET), menu("Widget"), "<CR>", "x", answer(RESOLVE) },
    { "Widgetx" },
    ft = "cpp",
    resolves = true,
  },
  {
    "R1 nothing while resolving",
    { "" },
    { type_name("Wid", WIDGET), menu("Widget"), "<Tab>", answer(RESOLVE) },
    { "Widget" },
    ft = "cpp",
    resolves = true,
  },
  { "R2 letter right after Tab", WORDS, { type_name("Wid"), menu("Widget"), "<Tab>x" }, { "# Widget", "Widgetx" } },
  { "R2 letter right after Enter", WORDS, { type_name("Wid"), menu("Widget"), "<CR>x" }, { "# Widget", "Widgetx" } },
  { "R2 bracket right after Tab", WORDS, { type_name("Wid"), menu("Widget"), "<Tab>;" }, { "# Widget", "Widget;" } },
  {
    "R2 Enter right after Enter",
    WORDS,
    { type_name("Wid"), menu("Widget"), "<CR><CR>" },
    { "# Widget", "Widget", "" },
  },
  -- 文字と Tab が続けて届いても、1 つずつ打ったときと同じになる
  { "R2 Tab right after a letter", WORDS, { type_name("Wid"), menu("Widget"), "g<Tab>;" }, { "# Widget", "Widget;" } },
  {
    "R2 Tab right after letters that no item has",
    WORDS,
    { type_name("Wid"), menu("Widget"), "qqq<Tab>;" },
    { "# Widget", "Widqqq  ;" },
  },
  {
    "R2 Tab later than letters that no item has",
    WORDS,
    { type_name("Wid"), menu("Widget"), "qqq", "<Tab>;" },
    { "# Widget", "Widqqq  ;" },
  },
  {
    "R2 Tab right after a letter while the server is silent",
    { "" },
    { type_name("Wid", WIDGET), menu("Widget"), "g<Tab>;" },
    { "Widget;" },
    ft = "cpp",
  },
  {
    "R2 Tab right after the rest of a keyword",
    { "for", "" },
    { type_name("fo"), menu("for"), "r<Tab>" },
    "for (",
    ft = "cpp",
  },
  {
    "R2 Tab later than the rest of a keyword",
    { "for", "" },
    { type_name("fo"), menu("for"), "r", "<Tab>" },
    "for (",
    ft = "cpp",
  },
  { "R2 letter later than Tab", WORDS, { type_name("Wid"), menu("Widget"), "<Tab>", "x" }, { "# Widget", "Widgetx" } },
  {
    "R3 server not ready",
    { CLASS },
    { type_name("Node"), menu("LampNode"), "<CR>" },
    { CLASS .. "Node", "" },
    ft = "cpp",
  },
  {
    "R3 item that adds an include",
    { CLASS },
    { type_name("Node", NODE_IMPORT), menu("•Node"), "<CR>" },
    { CLASS .. "Node", "" },
    ft = "cpp",
  },
  {
    "R3 item without an include",
    { CLASS },
    { type_name("Node", NODE), menu("Node"), "<CR>" },
    { CLASS .. "Node", "" },
    ft = "cpp",
  },
  {
    "R3 rest of the name and Enter at once",
    WORDS,
    { type_name("Wid"), menu("Widget"), "get<CR>" },
    { "# Widget", "Widget", "" },
  },
  {
    "R3 > and Enter at once",
    { "#include <" },
    { type_name("string.hpp", HEADER), menu("string.hpp>"), "><CR>" },
    { "#include <string.hpp>", "" },
    ft = "cpp",
  },
  {
    "R3 > and Enter one by one",
    { "#include <" },
    { type_name("string.hpp", HEADER), menu("string.hpp>"), ">", "<CR>" },
    { "#include <string.hpp>", "" },
    ft = "cpp",
  },
  {
    "R4 nothing typed",
    BODY,
    { accept_publish, answer(SIGNATURE, VOID) },
    { "void f() {", "  publish();", "}" },
    ft = "cpp",
    row = 2,
  },
  {
    "R4 bracket typed",
    BODY,
    { accept_publish, ")", answer(SIGNATURE, VOID) },
    { "void f() {", "  publish())", "}" },
    ft = "cpp",
    row = 2,
  },
  {
    "R4 another call typed",
    BODY,
    { accept_publish, "<C-w><C-w><C-w>", "value(1)", answer(SIGNATURE, VOID) },
    { "void f() {", "  value(1)", "}" },
    ft = "cpp",
    row = 2,
  },
  { "R5 nothing typed", { "a=1 ;" }, { "<CR>", answer(FORMAT, TRIM) }, { "a = 1;", "" }, ft = "cpp" },
  { "R5 letter typed", { "a=1 ;" }, { "<CR>", "x", answer(FORMAT, TRIM) }, { "a=1 ;", "x" }, ft = "cpp" },
}

-- 性質が破れることが分かっていて、まだ直していない例の名前。通るようになったら、ここから外す
local KNOWN = {}

local failed, broken, total = 0, 0, 0
local function check(name, body)
  total = total + 1
  local known = vim.list_contains(KNOWN, name)
  local ok, err = pcall(body)
  if known and ok then
    failed = failed + 1
    io.write(("FAIL %s: passes now, remove it from KNOWN\n"):format(name))
  elseif not ok then
    failed, broken = failed + (known and 0 or 1), broken + (known and 1 or 0)
    io.write(("%s %s: %s\n"):format(known and "KNOWN" or "FAIL", name, (tostring(err):gsub("^[^:]+:%d+: ", ""))))
  end
end

--- 行頭の字下げは、ここでは問わない
local function same(got, want)
  if type(got) == "table" then
    got, want = vim.tbl_map(vim.trim, got), vim.tbl_map(vim.trim, want)
  end
  assert(
    vim.deep_equal(got, want),
    ("expected %s, got %s"):format(vim.inspect(want), vim.inspect(got)):gsub("%s+", " ")
  )
end

local function open(lines, row, ft, server, resolves)
  req("nvim_input", "<Esc>")
  settle()
  lua(
    [[
    local ft, lines, row = ...
    vim.snippet.stop()
    vim.bo.filetype = ft
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.api.nvim_win_set_cursor(0, { row, 0 })
  ]],
    ft,
    lines,
    row
  )
  lua("_G.serve(...)", server, resolves == true)
  wait_for("server", [[return #vim.lsp.get_clients({ bufnr = 0, method = "textDocument/completion" }) > 0]])
  req("nvim_input", "A")
  settle()
end

check("A1 A2 scheduled work and the menu wait for the queued keys", function()
  open({ "# Widget", "" }, 2, "conf", "clangd")
  lua([[
    _G.seen = {}
    vim.keymap.set("i", "<F5>", function()
      vim.schedule(function()
        table.insert(_G.seen, "scheduled: " .. vim.api.nvim_get_current_line())
      end)
      return ""
    end, { expr = true, buffer = 0 })
  ]])
  req("nvim_input", "W<F5>id")
  settle()
  same(lua("return _G.seen"), { "scheduled: Wid" })
  same(lua([[return require("blink.cmp").get_context().line]]), "Wid")
end)

check("A3 keys wait while <Cmd> waits", function()
  open({ "" }, 1, "conf", "clangd")
  lua([[
    _G.seen = {}
    function _G.slow()
      local done = false
      vim.defer_fn(function() done = true end, 50)
      vim.wait(5000, function() return done end, 5)
      table.insert(_G.seen, vim.api.nvim_get_current_line())
    end
    vim.keymap.set("i", "<F6>", function() return "<Cmd>lua _G.slow()<CR>" end, { expr = true, buffer = 0 })
  ]])
  req("nvim_input", "a<F6>bc")
  wait_for("the command", "return #_G.seen > 0")
  settle()
  same(lua("return _G.seen"), { "a" })
  same(req("nvim_get_current_line"), "abc")
end)

for _, case in ipairs(CASES) do
  check(case[1], function()
    open(case[2], case.row or #case[2], case.ft or "conf", "clangd", case.resolves)
    for _, step in ipairs(case[3]) do
      if type(step) == "function" then
        step()
      else
        req("nvim_input", step)
        settle()
      end
    end
    local lines = req("nvim_buf_get_lines", 0, 0, -1, false)
    if type(case[4]) == "string" then
      assert(vim.trim(lines[#case[2]]):find(case[4], 1, true) == 1, "got " .. vim.inspect(lines))
    else
      same(lines, case[4])
    end
  end)
end

vim.fn.jobstop(chan)
io.write(("%d passed, %d known to break, %d failed\n"):format(total - broken - failed, broken, failed))
os.exit(failed == 0 and 0 or 1)
