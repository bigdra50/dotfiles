-- 式の後ろに .if や .var と打って、文や式に変える候補（lua/config/postfix.lua）の性質を確かめる。
-- 実行: nvim -l scripts/nvim-postfix-test.lua
--
-- 性質（e は式、t はひな形の名前。打つ文字は、挿入モードで 1 文字ずつ送る）
--   P1 e.t と打って Tab か Enter で確定すると、e を含むひな形に置き換わり、最初の欄へカーソルが移る
--   P2 文を作るひな形（if、return、var など）は、文の先頭からの式の全体を受け取る
--      式を包むひな形（static_cast など）は、. の結び付く最も小さい式を受け取る
--   P3 文を作るひな形は、式がそれだけで 1 つの文になる場所でだけ候補に出る
--   P4 文字列、コメント、#include、-> と :: の後、表の無い filetype では候補に出ない。数値の直後では、2 文字打つまで出ない
--   P5 打った文字がメンバーの名前の先頭と一致する間は、メンバーが先に並ぶ。サーバーの応答より先には出ない
--   P6 打った文字がひな形の名前と同じで、それで始まるメンバーが無ければ、ひな形が先頭に並ぶ
--   P7 カーソルの直後に ; があれば、文を作るひな形は ; を重ねない
--   P8 置き換えるのは、式と .t だけ。前後の文字と、式の中の改行と字下げは変わらない
--   P9 文法に合う式に、文法に合う場所でどのひな形を使っても、構文の誤りは生じない
--      宣言を作る var は { } の中の文、2 つの値を作る beg は引数の並びで使う
--   P10 挿入モードを抜けた後の u で、挿入の前に戻る
--   P11 . の後では、ふつうのスニペットは候補に出ない
--
-- 前提: プラグインと、c、cpp、c_sharp のパーサーは導入済み
local WAIT_MS = 5000
local tmp = assert(vim.uv.fs_realpath(vim.fs.dirname(vim.fn.tempname())))

local MEMBERS = { "begin", "return_value", "resize", "do_work", "shift_if_needed" }

---@class Case
---@field [1] string 名前
---@field [2] string ファイル
---@field [3] string 打つ前（| がカーソル、␤ は改行）
---@field [4] string 打つキー。<MENU> は候補の一覧が出るまで、<IDLE> は同じ欄の文字がそろうまで待つ
---@field [5] string 打った後。| が無ければ、カーソルの位置は問わない
---@field members? string[] サーバーの返すメンバー。省くと、メンバーは無い
-- stylua: ignore
local CASES = {
  { "P1 if", "a.cpp", "void f() {␤  |␤}", "ok.if<MENU><Tab>x", "void f() {␤  if (ok) {␤    x|␤  }␤}" },
  { "P1 if by Enter", "a.cpp", "void f() {␤  |␤}", "ok.if<MENU><CR>x", "void f() {␤  if (ok) {␤    x|␤  }␤}" },
  { "P1 part of the name", "a.cpp", "void f() {␤  |␤}", "ok.whi<MENU><Tab>x", "void f() {␤  while (ok) {␤    x|␤  }␤}" },
  { "P1 var", "a.cpp", "void f() {␤  |␤}", "g(1).var<MENU><Tab>x<Tab>y", "void f() {␤  auto x = g(1);y|␤}" },
  { "P1 foreach", "a.cpp", "void f() {␤  |␤}", "xs.foreach<MENU><Tab><Tab>x<Tab>y", "void f() {␤  for (auto &&x : xs) {␤    y|␤  }␤}" },
  { "P1 static_cast", "a.cpp", "void f() {␤  g(|);␤}", "a.static_cast<MENU><Tab>int<Tab>y", "void f() {␤  g(static_cast<int>(a)y|);␤}" },
  { "P1 C", "a.c", "void f(void) {␤  |␤}", "ok.if<MENU><Tab>x", "void f(void) {␤  if (ok) {␤    x|␤  }␤}" },
  { "P1 C#", "a.cs", "class A {␤    void F() {␤        |␤    }␤}", "ok.if<MENU><Tab>x", "class A {␤    void F() {␤        if (ok)␤        {␤            x|␤        }␤    }␤}" },
  { "P1 C# var", "a.cs", "class A {␤    void F() {␤        |␤    }␤}", "G(1).var<MENU><Tab>x<Tab>", "class A {␤    void F() {␤        var x = G(1);|␤    }␤}" },
  { "P1 C# for", "a.cs", "class A {␤    void F() {␤        |␤    }␤}", "xs.for<MENU><Tab>k<Tab>Count<Tab>x", "class A {␤    void F() {␤        for (var k = 0; k < xs.Count; k++)␤        {␤            x|␤        }␤    }␤}" },
  { "P1 after a number", "a.cpp", "void f() {␤  |␤}", "a > 0.if<MENU><Tab>x", "void f() {␤  if (a > 0) {␤    x|␤  }␤}" },
  { "P1 after a real number", "a.cpp", "void f() {␤  |␤}", "a <lt> 1.5.wh<MENU><Tab>x", "void f() {␤  while (a < 1.5) {␤    x|␤  }␤}" },
  { "P1 after a name with a digit", "a.cpp", "void f() {␤  |␤}", "a1.i<MENU><Tab>x", "void f() {␤  if (a1) {␤    x|␤  }␤}" },
  { "P1 C# after a number", "a.cs", "class A {␤    void F() {␤        |␤    }␤}", "a > 0.if<MENU><Tab>x", "class A {␤    void F() {␤        if (a > 0)␤        {␤            x|␤        }␤    }␤}" },
  { "P4 float suffix", "a.cpp", "void f() {␤  g(0|);␤}", ".f<CR>x", "void f() {␤  g(0.f␤    x|);␤}" },
  { "P2 whole expression", "a.cpp", "void f() {␤  |␤}", "a == b.if<MENU><Tab>", "void f() {␤  if (a == b) {␤    |␤  }␤}" },
  { "P2 multiplication", "a.cpp", "void f() {␤  |␤}", "a * b.return<MENU><Tab>", "void f() {␤  return a * b;|␤}" },
  { "P2 negation of an operand", "a.cpp", "void f() {␤  |␤}", "ok.else<MENU><Tab>", "void f() {␤  if (!ok) {␤    |␤  }␤}" },
  { "P2 negation of an expression", "a.cpp", "void f() {␤  |␤}", "a == b.else<MENU><Tab>", "void f() {␤  if (!(a == b)) {␤    |␤  }␤}" },
  { "P2 parentheses", "a.cpp", "void f() {␤  |␤}", "(a + b).return<MENU><Tab>", "void f() {␤  return a + b;|␤}" },
  { "P2 smallest expression", "a.cpp", "void f() {␤  int x = |;␤}", "a + b.c().static_cast<MENU><Tab>int", "void f() {␤  int x = a + static_cast<int|>(b.c());␤}" },
  { "P2 pointer chain", "a.cpp", "void f() {␤  |␤}", "this->a[0].b().if<MENU><Tab>", "void f() {␤  if (this->a[0].b()) {␤    |␤  }␤}" },
  { "P2 type", "a.cpp", "void f() {␤  auto x = |;␤}", "std::vector<lt>int>.make_shared<MENU><Tab>", "void f() {␤  auto x = std::make_shared<std::vector<int>>(|);␤}" },
  { "P2 C# whole expression", "a.cs", "class A {␤    void F() {␤        |␤    }␤}", "a && b.return<MENU><Tab>", "class A {␤    void F() {␤        return a && b;|␤    }␤}" },
  { "P5 member first", "a.cpp", "void f() {␤  |␤}", "v.re<MENU><Tab>", "void f() {␤  v.resize|␤}", members = { "resize" } },
  { "P5 member that starts with the whole name", "a.cpp", "void f() {␤  |␤}", "v.do<MENU><Tab>", "void f() {␤  v.do_work|␤}", members = MEMBERS },
  { "P5 C# member in another case", "a.cs", "class A {␤    void F() {␤        |␤    }␤}", "v.re<MENU><Tab>", "class A {␤    void F() {␤        v.Resize|␤    }␤}", members = { "Resize" } },
  { "P6 loose match loses to the name", "a.cpp", "void f() {␤  |␤}", "v.if<MENU><Tab>", "void f() {␤  if (v) {␤    |␤  }␤}", members = MEMBERS },
  { "P6 C# member in another case loses to the name", "a.cs", "class A {␤    void F() {␤        |␤    }␤}", "v.var<MENU><Tab>x", "class A {␤    void F() {␤        var x| = v;␤    }␤}", members = { "Variance" } },
  { "P6 word in the buffer loses to the name", "a.cpp", "void f() {␤  if (a) {}␤  |␤}", "ok.if<MENU><Tab>", "void f() {␤  if (a) {}␤  if (ok) {␤    |␤  }␤}" },
  { "P7 var before a semicolon", "a.cpp", "void f() {␤  g(1)|;␤}", ".var<MENU><Tab>x<Tab>", "void f() {␤  auto x = g(1);|␤}" },
  { "P7 if before a semicolon", "a.cpp", "void f() {␤  ok|;␤}", ".if<MENU><Tab>", "void f() {␤  if (ok) {␤    |␤  }␤}" },
  { "P7 no semicolon to remove", "a.cpp", "void f() {␤  ok| // why;␤}", ".return<MENU><Tab>", "void f() {␤  return ok;| // why;␤}" },
  { "P8 multiple lines", "a.cpp", "void f() {␤  g(a,␤    b)|␤}", ".var<MENU><Tab>x", "void f() {␤  auto x| = g(a,␤    b);␤}" },
  { "P8 multiple lines in a template", "a.cpp", "void f() {␤    g(a,␤      b)|␤}", ".if<MENU><Tab>", "void f() {␤    if (g(a,␤      b)) {␤      |␤    }␤}" },
  { "P8 method chain", "a.cpp", "void f() {␤  a␤    .b()␤    |␤}", ".return<MENU><Tab>", "void f() {␤  return a␤    .b();|␤}" },
  { "P8 characters special to snippets", "a.cpp", "void f() {␤  |␤}", [[g("$1 \}").return<MENU><Tab>]], [[void f() {␤  return g("$1 \}");|␤}]] },
  { "P8 wide characters", "a.cpp", "void f() {␤  |␤}", 'g("あ").return<MENU><Tab>', 'void f() {␤  return g("あ");|␤}' },
  { "P8 statement on the left", "a.cpp", "void f() {␤  h(); |␤}", "ok.return<MENU><Tab>", "void f() {␤  h(); return ok;|␤}" },
  { "P8 lambda on one line", "a.cpp", "void f() {␤  g([] { | });␤}", "ok.return<MENU><Tab>", "void f() {␤  g([] { return ok;| });␤}" },
  { "P10 undo", "a.cpp", "void f() {␤  |␤}", "ok.if<MENU><Tab>x<Esc>uuu", "void f() {␤  ␤}" },
}

-- 出る候補の名前。S は文を作るひな形（if）、E は式を包むひな形（static_cast、C# は par）
---@type { [1]: string, [2]: string, [3]: string, [4]: string }[] 名前、ファイル、カーソルの位置を | で示したテキスト、S と E のうち出るもの
local OFFERED = {
  { "P3 statement", "a.cpp", "void f() {␤  ok.|␤}", "SE" },
  { "P3 after a label", "a.cpp", "void f() {␤  switch (a) {␤  case 1:␤    ok.|␤  }␤}", "SE" },
  { "P3 body of an if", "a.cpp", "void f() {␤  if (a)␤    ok.|␤}", "SE" },
  { "P3 in try", "a.cpp", "void f() {␤  try {␤    ok.|␤  } catch (...) {␤  }␤}", "SE" },
  { "P3 in catch", "a.cpp", "void f() {␤  try {␤  } catch (...) {␤    ok.|␤  }␤}", "SE" },
  { "P3 under #if", "a.cpp", "void f() {␤#if A␤  ok.|␤#endif␤}", "SE" },
  { "P3 in a lambda", "a.cpp", "void f() {␤  g([this] {␤    ok.|␤  });␤}", "SE" },
  { "P3 in a method", "a.cpp", "class A : public B {␤public:␤  void f() {␤    ok.|␤  }␤};", "SE" },
  { "P3 before a statement", "a.cpp", "void f() {␤  ok.|␤  g();␤}", "SE" },
  { "P3 argument", "a.cpp", "void f() {␤  g(ok.|);␤}", "E" },
  { "P3 unclosed argument", "a.cpp", "void f() {␤  g(ok.|␤}", "E" },
  { "P3 initializer", "a.cpp", "void f() {␤  auto x = ok.|␤}", "E" },
  { "P3 braced initializer", "a.cpp", "void f() {␤  T x{ok.|};␤}", "E" },
  { "P3 right side of an assignment", "a.cpp", "void f() {␤  x = ok.|␤}", "E" },
  { "P3 return", "a.cpp", "void f() {␤  return ok.|␤}", "E" },
  { "P3 left operand", "a.cpp", "void f() {␤  ok.| + 1;␤}", "E" },
  { "P3 condition", "a.cpp", "void f() {␤  if (ok.|) {}␤}", "E" },
  { "P3 field initializer", "a.cpp", "class A {␤  int x = ok.|␤};", "E" },
  { "P3 braces in an argument", "a.cpp", "void f() {␤  g({a, ok.|});␤}", "E" },
  { "P3 braced return", "a.cpp", "void f() {␤  return {ok.|};␤}", "E" },
  { "P3 whole line before a semicolon", "a.cpp", "void f() {␤  a = b;␤  ok.| ;␤}", "SE" },
  { "P3 for header", "a.cpp", "void f() {␤  for (ok.|; a; b) {}␤}", "E" },
  { "P3 before a semicolon", "a.cpp", "void f() {␤  ok.|;␤}", "SE" },
  { "P3 argument before a semicolon", "a.cpp", "void f() {␤  auto x = ok.|;␤}", "E" },
  { "P3 in a namespace", "a.cpp", "namespace a {␤  ok.|␤}", "E" },
  { "P3 at the top", "a.cpp", "ok.|", "E" },
  { "P3 in a class", "a.cpp", "class A {␤  ok.|␤};", "" },
  { "P3 C# statement", "a.cs", "class A {␤    void F() {␤        ok.|␤    }␤}", "SE" },
  {
    "P3 C# in try",
    "a.cs",
    "class A {␤    void F() {␤        try␤        {␤            ok.|␤        }␤        catch (Exception e)␤        {␤        }␤    }␤}",
    "SE",
  },
  {
    "P3 C# in catch",
    "a.cs",
    "class A {␤    void F() {␤        try␤        {␤        }␤        catch (Exception e)␤        {␤            ok.|␤        }␤    }␤}",
    "SE",
  },
  {
    "P3 C# under #if",
    "a.cs",
    "class A {␤    void F() {␤#if UNITY_EDITOR␤        ok.|␤#endif␤    }␤}",
    "SE",
  },
  { "P3 C# argument", "a.cs", "class A {␤    void F() {␤        G(ok.|);␤    }␤}", "E" },
  { "P3 C# initializer", "a.cs", "class A {␤    void F() {␤        var x = ok.|␤    }␤}", "E" },
  {
    "P3 C# object initializer",
    "a.cs",
    "class A {␤    void F() {␤        var x = new T { Y = ok.| };␤    }␤}",
    "E",
  },
  {
    "P3 C# lambda",
    "a.cs",
    "class A {␤    void F() {␤        G(() => {␤            ok.|␤        });␤    }␤}",
    "SE",
  },
  {
    "P3 C# collection initializer",
    "a.cs",
    "class A {␤    void F() {␤        var x = new L { ok.| };␤    }␤}",
    "E",
  },
  { "P3 C# expression body", "a.cs", "class A {␤    bool F() => ok.|␤}", "E" },
  { "P3 C# declaration", "a.cs", "class A {␤    void F() {␤        int x = ok.|;␤    }␤}", "E" },
  { "P4 string", "a.cpp", 'void f() {␤  g("ok.|");␤}', "" },
  { "P4 line comment", "a.cpp", "void f() {␤  // ok.|␤}", "" },
  { "P4 block comment", "a.cpp", "void f() {␤  /* ok.| */␤}", "" },
  { "P4 open comment", "a.cpp", "void f() {␤  /* ok.|␤}", "" },
  { "P4 include", "a.cpp", "#include <ok.|>", "" },
  { "P4 number", "a.cpp", "void f() {␤  a > 1.|␤}", "" },
  { "P4 arrow", "a.cpp", "void f() {␤  p->|␤}", "" },
  { "P4 scope", "a.cpp", "void f() {␤  std::|␤}", "" },
  { "P4 no expression", "a.cpp", "void f() {␤  .|␤}", "" },
  { "P4 variadic", "a.cpp", "void f(int a, ...|) {}", "" },
  { "P4 C# using", "a.cs", "using System.|", "" },
  { "P4 C# namespace", "a.cs", "namespace A.|", "" },
  { "P4 C# number", "a.cs", "class A {␤    void F() {␤        G(1.|);␤    }␤}", "" },
  { "P4 C# comment", "a.cs", "class A {␤    /// ok.|␤    void F() {}␤}", "" },
  { "P4 Lua", "a.lua", "ok.|", "" },
}

-- P9 で組み合わせる式と、式を置く場所。S は文を作るひな形、E は式を包むひな形を使う場所
-- stylua: ignore
local GRAMMAR = {
  ["a.cpp"] = {
    expressions = {
      "a", "a.b", "a->b()", "a[1]", "*p", "!a", "-a", "a + b", "a * b", "a == b && c", "a < b", "a ? b : c", "(a)", "(a + b)",
      "g(a, b)", "std::max(a, b)", "A{1}", "[](int x) { return x; }(1)", '"s"', "co_await a", "std::vector<int>(1)", "a, b",
    },
    S = { "void f() { @ }", "void f() {␤  @␤}", "void f() {␤  if (z)␤    @␤}", "void f() {␤  @;␤  z();␤}", "struct A {␤  void f() {␤    for (;;) {␤      @␤    }␤  }␤};" },
    E = { "void f() { z(@); }", "void f() {␤  auto z = @;␤}", "int z = @;", "void f() { return @; }", "void f() { z = y + @; }" },
  },
  ["a.c"] = {
    expressions = { "a", "a.b", "a->b()", "a[1]", "*p", "!a", "a + b", "a * b", "a == b && c", "(a + b)", "g(a, b)" },
    S = { "void f(void) { @ }", "void f(void) {␤  if (z)␤    @␤}", "void f(void) {␤  @;␤  z();␤}" },
  },
  ["a.cs"] = {
    expressions = {
      "a", "a.b", "a.b()", "a?.b", "a[1]", "!a", "a + b", "a == b && c", "a ?? b", "(a)", "(a + b)", "G(a, b)", "G<int>(a)", "new A(1)",
      '"s"', '$"{a}"', "this.a", "await a", "a is B",
    },
    S = { "class A { void F() { @ } }", "class A {␤    void F() {␤        @␤        Z();␤    }␤}", "class A { void F() { @; } }", "class A { void F() { if (z) @ } }" },
    E = { "class A { void F() { Z(@); } }", "class A { void F() { var z = @; } }", "class A { void F() { return @; } }" },
  },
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
lua([[
  require("lazy").load({ plugins = { "blink.cmp", "nvim-autopairs" } })
  require("blink.cmp.config").fuzzy.frecency.enabled = false

  --- . の後でだけ、メンバーを返すサーバー
  local function complete()
    local before = vim.api.nvim_get_current_line():sub(1, vim.api.nvim_win_get_cursor(0)[2])
    if not before:find("%.%w*$") then
      return { isIncomplete = false, items = {} }
    end
    return {
      isIncomplete = false,
      items = vim.tbl_map(function(name)
        return { label = " " .. name, filterText = name, insertText = name, sortText = name, kind = 5 }
      end, _G.members),
    }
  end

  function _G.open(file, lines, row, col, members, delay)
    for _, client in ipairs(vim.lsp.get_clients()) do
      client:stop(true)
    end
    vim.cmd("silent! %bwipeout!")
    _G.members, _G.delay = members, delay
    vim.cmd.edit(file)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    -- テキストを置いたことは、u で戻らないようにする
    local levels = vim.bo.undolevels
    vim.bo.undolevels = -1
    vim.api.nvim_buf_set_lines(0, 0, 1, false, { lines[1] })
    vim.bo.undolevels = levels
    vim.treesitter.get_parser(0):parse()
    vim.api.nvim_win_set_cursor(0, { row, col })
    vim.lsp.start({
      name = "mock",
      cmd = function(dispatchers)
        return {
          request = function(method, params, callback)
            local result
            if method == "initialize" then
              result = { capabilities = { completionProvider = { triggerCharacters = { "." } } } }
            elseif method == "textDocument/completion" then
              result = complete()
            end
            vim.defer_fn(function() callback(nil, result) end, method:find("completion") and _G.delay or 0)
            return true, 1
          end,
          notify = function() return true end,
          is_closing = function() return false end,
          terminate = function() dispatchers.on_exit(0, 15) end,
        }
      end,
    })
  end

  --- カーソルの位置で出る、ひな形の候補
  function _G.offered()
    local row, col = unpack(vim.api.nvim_win_get_cursor(0))
    return require("config.postfix").items({
      line = vim.api.nvim_get_current_line(),
      cursor = { row, col },
      bounds = { start_col = col + 1, length = 0 },
    })
  end

  --- 今のテキストの、構文の誤りの数
  function _G.errors()
    local parser, count = vim.treesitter.get_parser(0), 0
    local function walk(node)
      if node:type() == "ERROR" or node:missing() then
        count = count + 1
      end
      for child in node:iter_children() do
        walk(child)
      end
    end
    walk(parser:parse(true)[1]:root())
    return count
  end

  --- 場所と式とひな形のすべての組み合わせで、構文の誤りが生じたものを返す
  function _G.grammar(expressions, frames, kind)
    local broken, count = {}, 0
    for _, frame in ipairs(frames) do
      for _, expression in ipairs(expressions) do
        --- @ を 式. に置き換え、その直後の行と桁を返す
        local function put()
          local before, after = frame:match("^(.-)@(.*)$")
          before = before:gsub("␤", "\n") .. expression .. "."
          vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(before .. after:gsub("␤", "\n"), "\n"))
          local _, row = before:gsub("\n", "")
          return row + 1, #before:match("[^\n]*$")
        end
        local row, col = put()
        vim.api.nvim_win_set_cursor(0, { row, math.min(col, #vim.api.nvim_get_current_line() - 1) })
        local items = require("config.postfix").items({
          line = vim.api.nvim_get_current_line(),
          cursor = { row, col },
          bounds = { start_col = col + 1, length = 0 },
        })
        for _, item in ipairs(items) do
          local fits = item.postfix.statement == (kind == "S")
            and not (expression == "a is B" and kind == "E") -- . の左は、値ではなく型
            and not (item.label == "var" and frame:find("if (z)", 1, true))
            and not (item.label:find("^c?beg$") and not frame:find("z(@)", 1, true))
          if fits then
            count = count + 1
            put()
            local done = require("config.postfix").finish(vim.deepcopy(item))
            local edits = vim.list_extend({}, done.additionalTextEdits)
            table.insert(edits, { range = done.textEdit.range, newText = item.detail })
            vim.lsp.util.apply_text_edits(edits, vim.api.nvim_get_current_buf(), "utf-8")
            if _G.errors() > 0 then
              table.insert(broken, expression .. "." .. item.label .. " => " .. table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "␤"))
            end
          end
        end
      end
    end
    return broken, count
  end
]])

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

local function menu()
  return lua([[return require("blink.cmp").is_menu_visible()]])
end

local function type_keys(keys)
  local i = 1
  while i <= #keys do
    local key = keys:match("^<%w+>", i) or keys:sub(i, i)
    if key == "<MENU>" then
      assert(vim.wait(WAIT_MS, menu, 20), "no menu")
      vim.wait(150)
    elseif key == "<IDLE>" then
      vim.wait(800)
    else
      req("nvim_input", key)
      vim.wait(key:find("^<") and 150 or 30)
    end
    i = i + #key
  end
  vim.wait(200)
end

local function open(file, text, members, delay)
  req("nvim_input", "<Esc><Esc>") -- 後で抜けると、置いたカーソルが 1 つ左へずれる
  vim.wait(50)
  local lines, row, col = parse(text)
  lua("_G.open(...)", tmp .. "/" .. file, lines, row, col, members or {}, delay or 0)
  assert(
    vim.wait(WAIT_MS, function()
      return lua([[return #vim.lsp.get_clients({ bufnr = 0, method = "textDocument/completion" })]]) > 0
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

local function test(name, run)
  local ok, err = pcall(run)
  if not ok then
    failed = failed + 1
    io.write(("FAIL %s: %s\n"):format(name, err))
  end
end

for _, case in ipairs(CASES) do
  local name, file, before, keys, after = unpack(case)
  test(name, function()
    open(file, before, case.members)
    req("nvim_input", "a")
    vim.wait(50)
    lua("vim.api.nvim_win_set_cursor(0, { ... })", select(2, parse(before)))
    type_keys(keys)
    check(name, after:find("|", 1, true) and state() or (state():gsub("|", "")), after)
  end)
end

for _, case in ipairs(OFFERED) do
  local name, file, text, want = unpack(case)
  test(name, function()
    open(file, text)
    req("nvim_input", "a")
    vim.wait(50)
    lua("vim.api.nvim_win_set_cursor(0, { ... })", select(2, parse(text)))
    local found = {}
    for _, label in ipairs(lua([[return vim.tbl_map(function(item) return item.label end, _G.offered())]])) do
      found[label] = true
    end
    local wraps = found[file == "a.cs" and "par" or "static_cast"]
    check(name, (found["if"] and "S" or "") .. (wraps and "E" or ""), want)
  end)
end

local function labels(filter)
  return lua(
    [[
    local ids, items = ..., {}
    for _, item in ipairs(require("blink.cmp").get_items()) do
      if ids == "postfix" and item.postfix or item.source_id == ids then
        table.insert(items, item.label)
      end
    end
    return items
  ]],
    filter
  )
end

test("P5 slow server", function()
  open("a.cpp", "void f() {␤  |␤}", { "resize" }, 800)
  req("nvim_input", "a")
  type_keys("v.re")
  check("P5 nothing before the answer", labels("postfix"), {})
  vim.wait(1200)
  check("P5 after the answer", vim.list_contains(labels("postfix"), "return"), true)
end)

test("P11", function()
  open("a.cpp", "void f() {␤  |␤}")
  req("nvim_input", "a")
  type_keys("ok.<MENU>wh")
  check("P11 after a dot", labels("snippets"), {})
  type_keys("<Esc>occ<BS><BS>wh<MENU>")
  check("P11 elsewhere", vim.list_contains(labels("snippets"), "while"), true)
end)

for file, grammar in pairs(GRAMMAR) do
  for _, kind in ipairs(grammar.E and { "S", "E" } or { "S" }) do
    test("P9 " .. file .. " " .. kind, function()
      open(file, "|")
      local broken, count = unpack(lua("return { _G.grammar(...) }", grammar.expressions, grammar[kind], kind))
      check(("P9 %s %s"):format(file, kind), broken, {})
      -- 1 つも試していないのに通ったことにしない
      check(("P9 %s %s: tried"):format(file, kind), count >= #grammar.expressions * #grammar[kind], true)
    end)
  end
end

local messages = lua([[return vim.fn.execute("messages")]])
check("no errors", messages:match("E%d+:[^\n]*") or messages:match("Error[^\n]*"), nil)

vim.fn.jobstop(chan)
vim.fn.delete(tmp, "rf")
io.write(("%d passed, %d failed\n"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
