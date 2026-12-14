-- 打った文字をきっかけに、言語サーバーの編集を受け取る処理（lua/config/typing.lua）の性質を確かめる。
-- 実行: nvim -l scripts/nvim-typing-test.lua
--
-- 性質（打つ文字は、挿入モードで 1 文字ずつ送る）
--   T1 C# では ; と } と Enter、C++ では Enter を打つと、サーバーの返した整形が反映される
--   T2 C と C++ では、.clang-format が上の階層に無いファイルの整形を求めない
--   T3 C、C++、C# のほかの言語とコメントの中では、サーバーが対応していても整形を求めない
--   T4 補完を確定した Enter では、整形を求めない
--   T5 応答が届く前に次の文字を打つと、その応答は捨てる
--   T6 編集の前後で、カーソルの左右にある文字は変わらない
--   T7 マクロの記録中と実行中は、何も求めない
--   T8 C# で、/// だけの行になったとき、サーバーの返したひな形が入り、カーソルは説明の欄に移る。ほかの / では何も求めない
--   T9 挿入モードを抜けた後の u の 1 回で、整形と /// の展開を含めて、挿入の前に戻る
--
-- 前提: プラグインは導入済み。模擬サーバーは、clangd と roslyn が実際に返した編集と同じ形で返す
local WAIT_MS = 5000
local tmp = assert(vim.uv.fs_realpath(vim.fs.dirname(vim.fn.tempname())))
for _, dir in ipairs({ "styled", "plain" }) do
  vim.fn.mkdir(tmp .. "/" .. dir, "p")
end
vim.fn.writefile({ "BasedOnStyle: Google" }, tmp .. "/styled/.clang-format")

local DOC = ' <summary>␤    /// |␤    /// </summary>␤    /// <param name="a"></param>'

---@class Case
---@field [1] string 名前
---@field [2] string ファイル。フォルダーで .clang-format の有無が決まる
---@field [3] string 打つ前（| がカーソル、␤ は改行）
---@field [4] string 打つキー
---@field [5] string 打った後。| が無ければ、カーソルの位置は問わない
---@field [6] string[] サーバーに求めたきっかけの文字
---@field indent? string Enter の後の行に、サーバーが求める字下げ
---@field delay? integer 応答を遅らせる時間（ms）
-- stylua: ignore
local CASES = {
  { "T1 C# semicolon", "plain/a.cs", "    |", "a=b+1 ;", "    a = b + 1;|", { ";" } },
  { "T1 C# semicolon over brackets", "plain/a.cs", "    a=f(1|)", ";", "    a = f(1);|", { ";" } },
  { "T1 C# brace", "plain/a.cs", "    { a=1;|}", "}", "    { a = 1;}|", { "}" } },
  { "T1 C# Enter", "plain/a.cs", "    a=1|", "<CR>b", "    a = 1␤    b|", { "\n" } },
  { "T1 C++ Enter", "styled/a.cpp", "  a=1 ;|", "<CR>", "  a = 1;␤  |", { "\n" }, indent = "  " },
  { "T1 C Enter", "styled/a.c", "  a=1 ;|", "<CR>", "  a = 1;␤  |", { "\n" }, indent = "  " },
  { "T2 C++ without a style", "plain/a.cpp", "  a=1 ;|", "<CR>", "  a=1 ;␤  |", {}, indent = "  " },
  { "T2 C without a style", "plain/a.c", "  a=1 ;|", "<CR>", "  a=1 ;␤  |", {}, indent = "  " },
  { "T3 Lua", "styled/a.lua", "a=1 |", ";", "a=1 ;|", {} },
  { "T3 TypeScript", "styled/a.ts", "a=1 |", ";", "a=1 ;|", {} },
  { "T3 open comment", "styled/a.cpp", "    /* a=1|", "<CR>b", "    /* a=1␤     * b|", {}, indent = "    " },
  { "T3 block comment", "styled/a.cpp", "    /* a=1| */", "<CR>b", "    /* a=1␤     * b|*/", {}, indent = "    " },
  { "T3 line comment", "plain/a.cs", "    // a=1|", ";", "    // a=1;|", {} },
  { "T3 new line comment", "plain/a.cs", "    |", "// a=1;", "    // a=1;|", {} },
  { "T4 Enter accepts", "plain/a.cs", "    a=1; |", "sto<MENU><CR><IDLE>", "    a=1; stop|", {} },
  { "T4 Enter accepts several lines", "plain/a.cs", "    a=1; |", "blo<MENU><CR><IDLE>", "    a=1; {␤        |␤    }", {} },
  { "T5 late answer", "plain/a.cs", "    a=1|", ";x", "    a=1;x|", { ";" }, delay = 400 },
  { "T6 deeper indent", "styled/a.cpp", "    a=1;|", "<CR>b", "    a = 1;␤      b|", { "\n" }, indent = "      " },
  { "T6 shallower indent", "styled/a.cpp", "    a=1;|", "<CR>b", "    a = 1;␤  b|", { "\n" }, indent = "  " },
  { "T6 text after the cursor", "styled/a.cpp", "    a=1;|c=2;", "<CR>b", "    a = 1;␤      b|c=2;", { "\n" }, indent = "      " },
  { "T6 between statements", "plain/a.cs", "    a=1| b = 2;", ";x", "    a = 1;x| b = 2;", { ";" } },
  { "T6 wide characters", "plain/a.cs", '    a="あ"+b|', ";x", '    a = "あ" + b;x|', { ";" } },
  { "T8 template", "plain/a.cs", "    |␤    void F(int a) {}", "///", "    ///" .. DOC .. "␤    void F(int a) {}", { "/" } },
  { "T8 typing in the template", "plain/a.cs", "    |␤    void F(int a) {}", "///<IDLE>x", "    ///" .. DOC:gsub("|", "x|") .. "␤    void F(int a) {}", { "/" } },
  { "T8 after code", "plain/a.cs", "    a(); |", "///", "    a(); ///|", {} },
  { "T8 two slashes", "plain/a.cs", "    |", "//", "    //|", {} },
  { "T8 four slashes", "plain/a.cs", "    ///|", "/", "    ////|", {} },
  { "T8 text after the cursor", "plain/a.cs", "    //| a", "/", "    ///| a", {} },
  { "T8 not in C++", "styled/a.cpp", "    |", "///", "    ///|", {} },
  { "T9 undo formatting", "plain/a.cs", "    |", "a=b+1 ;<IDLE><Esc>u", "    ", { ";" } },
  { "T9 undo the template", "plain/a.cs", "    |␤    void F(int a) {}", "///<IDLE>x<Esc>u", "    ␤    void F(int a) {}", { "/" } },
}

local chan = vim.fn.jobstart({
  vim.v.progpath,
  "--embed",
  "-n",
  "-i",
  "NONE",
  "--cmd",
  "let g:auto_session_enabled = v:false",
}, {
  rpc = true,
  cwd = tmp,
  env = {
    XDG_STATE_HOME = tmp .. "/state", -- blink.cmp の記録を、普段の記録に混ぜない
    MISE_STATE_DIR = vim.env.MISE_STATE_DIR or (vim.env.XDG_STATE_HOME or vim.fn.expand("~/.local/state")) .. "/mise",
  },
})

local function req(...)
  return vim.rpcrequest(chan, ...)
end

local function lua(code, ...)
  return req("nvim_exec_lua", code, { ... })
end

lua([[
  package.loaded["mason-tool-installer"] = { run_on_start = function() end } -- ツールを入れ始めないようにする
  package.loaded["config.csharpier"] = { warm = function() end, formatter = {} } -- 整形のプロセスを常駐させない
  vim.lsp.enable = function() end -- 本物のサーバーを使わない
]])
req("nvim_ui_attach", 120, 40, { rgb = true })
vim.wait(1500)
lua(
  [[
  require("lazy").load({ plugins = { "blink.cmp", "nvim-autopairs" } })
  require("blink.cmp.config").fuzzy.frecency.enabled = false
  _G.DOC = ...

  local function line(row)
    return vim.api.nvim_buf_get_lines(0, row, row + 1, false)[1]
  end

  --- text の byte 文字目を、プロトコルの位置（UTF-16）にする
  local function at(row, byte)
    return { line = row, character = vim.str_utfindex(line(row), "utf-16", byte) }
  end

  --- = と + の左右に空白を入れ、; の前の空白を除く編集。Enter では前の行を直す
  local function format(params)
    local row = params.position.line - (params.ch == "\n" and 1 or 0)
    local text, edits = line(row), {}
    for pos in text:gmatch("()[=+]") do
      for _, gap in ipairs({ { pos - 1, pos - 1 }, { pos + 1, pos } }) do
        if text:sub(gap[1], gap[1]) ~= " " then
          table.insert(edits, { newText = " ", range = { start = at(row, gap[2]), ["end"] = at(row, gap[2]) } })
        end
      end
    end
    for from, to in text:gmatch("() +();") do
      table.insert(edits, { newText = "", range = { start = at(row, from - 1), ["end"] = at(row, to - 1) } })
    end
    if params.ch == "\n" and _G.indent then -- clangd は、行末からカーソルまでを改行と字下げに置き換える
      table.insert(edits, { newText = "\n" .. _G.indent, range = { start = at(row, #text), ["end"] = params.position } })
    end
    return edits
  end

  local handlers = {
    initialize = function()
      local capabilities = {
        completionProvider = vim.empty_dict(),
        documentOnTypeFormattingProvider = { firstTriggerCharacter = "}", moreTriggerCharacter = { ";", "\n" } },
      }
      if vim.bo.filetype == "cs" then
        capabilities._vs_onAutoInsertProvider = { _vs_triggerCharacters = { "'", "/", "\n", '"' } }
      end
      return { capabilities = capabilities }
    end,
    ["textDocument/completion"] = function()
      return {
        isIncomplete = false,
        items = {
          { label = "stop", kind = 14 },
          { label = "block", kind = 15, insertText = "{\n\t$0\n}", insertTextFormat = 2 },
        },
      }
    end,
    ["textDocument/onTypeFormatting"] = function(params)
      table.insert(_G.asked, params.ch)
      return format(params)
    end,
    ["textDocument/_vs_onAutoInsert"] = function(params)
      table.insert(_G.asked, params._vs_ch)
      return {
        _vs_textEditFormat = 2,
        _vs_textEdit = { newText = _G.DOC, range = { start = params._vs_position, ["end"] = params._vs_position } },
      }
    end,
  }

  function _G.open(file, lines, row, col, indent, delay)
    for _, client in ipairs(vim.lsp.get_clients()) do
      client:stop(true)
    end
    vim.cmd("silent! %bwipeout!")
    _G.asked, _G.indent, _G.delay = {}, indent, delay
    vim.cmd.edit(file)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.bo.shiftwidth, vim.bo.tabstop = 4, 4
    vim.api.nvim_win_set_cursor(0, { row, col })
    vim.lsp.start({
      name = "mock",
      cmd = function(dispatchers)
        return {
          request = function(method, params, callback)
            local result = handlers[method] and handlers[method](params) or nil
            local late = method:find("^textDocument/o") or method:find("_vs_")
            vim.defer_fn(function() callback(nil, result) end, late and _G.delay or 0)
            return true, 1
          end,
          notify = function() return true end,
          is_closing = function() return false end,
          terminate = function() dispatchers.on_exit(0, 15) end,
        }
      end,
    })
  end
]],
  (DOC:gsub("␤", "\n"):gsub("|", "$0"))
)

---@param text string
---@return string[] lines, integer row, integer col
local function parse(text)
  local lines = vim.split(text, "␤", { plain = true })
  for row, line in ipairs(lines) do
    local col = line:find("|", 1, true)
    if col then
      lines[row] = line:sub(1, col - 1) .. line:sub(col + 1)
      return lines, row, col - 1
    end
  end
  error("no cursor: " .. text)
end

--- 行とカーソルを、例と同じ書き方で返す
local function state()
  local lines = req("nvim_buf_get_lines", 0, 0, -1, false)
  local row, col = unpack(req("nvim_win_get_cursor", 0))
  lines[row] = lines[row]:sub(1, col) .. "|" .. lines[row]:sub(col + 1)
  return table.concat(lines, "␤")
end

--- キーを 1 つずつ送る。<MENU> は候補の一覧が出るまで、<IDLE> はサーバーの応答が反映されるまで待つ
local function type_keys(keys)
  local i = 1
  while i <= #keys do
    local key = keys:match("^<%w+>", i) or keys:sub(i, i)
    if key == "<MENU>" then
      assert(
        vim.wait(WAIT_MS, function()
          return lua([[return require("blink.cmp").is_menu_visible()]])
        end, 20),
        "no menu"
      )
      vim.wait(150)
    elseif key == "<IDLE>" then
      vim.wait(300)
    else
      req("nvim_input", key)
      vim.wait(30)
    end
    i = i + #key
  end
  vim.wait(200)
end

local function open(file, text, case)
  req("nvim_input", "<Esc>") -- 後で抜けると、置いたカーソルが 1 つ左へずれる
  vim.wait(50)
  local lines, row, col = parse(text)
  lua("_G.open(...)", tmp .. "/" .. file, lines, row, col, case.indent, case.delay)
  assert(
    vim.wait(WAIT_MS, function()
      return lua([[return #vim.lsp.get_clients({ bufnr = 0, method = "textDocument/onTypeFormatting" })]]) > 0
    end, 20),
    "no server"
  )
end

local passed, failed = 0, 0
local function check(name, got, want)
  if vim.deep_equal(got, want) then
    passed = passed + 1
  else
    failed = failed + 1
    io.write(("FAIL %s\n  expected %s\n  got      %s\n"):format(name, vim.inspect(want), vim.inspect(got)))
  end
end

for _, case in ipairs(CASES) do
  local name, file, before, keys, after, asked = unpack(case)
  local ok, err = pcall(function()
    open(file, before, case)
    req("nvim_input", "i")
    vim.wait(50)
    type_keys(keys)
    if case.delay then
      vim.wait(case.delay + 200)
    end
    check(name, after:find("|", 1, true) and state() or (state():gsub("|", "")), after)
    check(name .. ": requests", lua("return _G.asked"), asked)
  end)
  if not ok then
    failed = failed + 1
    io.write(("FAIL %s: %s\n"):format(name, err))
  end
end

-- 記録したとおりに再生されるよう、記録中も実行中も文字を変えない
open("plain/a.cs", "|", {})
type_keys("qqoa=1;<Esc>q")
check("T7 recording", state(), "␤a=1|;")
type_keys("@q")
check("T7 replaying", state(), "␤a=1;␤a=1|;")
check("T7 requests", lua("return _G.asked"), {})

local messages = lua([[return vim.fn.execute("messages")]])
check("no errors", messages:match("E%d+:[^\n]*") or messages:match("Error[^\n]*"), nil)

vim.fn.jobstop(chan)
vim.fn.delete(tmp, "rf")
io.write(("%d passed, %d failed\n"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
