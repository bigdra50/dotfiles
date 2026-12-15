-- 式の後ろに .if や .var と打って、文や式に変える候補（lua/config/postfix.lua）の性質と、それを示す例
-- scripts/nvim-postfix-test.lua が例をすべて流し、<leader>?（lua/config/help.lua）が今の filetype の例を出す
--
-- 性質の e は式、t はひな形の名前。例の | はカーソル、␤ は改行
--   expanded: { 名前, ファイル, 打つ前, 打つキー, 打った後, members = サーバーが返すメンバー }
--     打つキーの <MENU> は候補の一覧が出るまで、<IDLE> は同じ欄の文字がそろうまで待つ。打った後に | が無ければ、カーソルの位置は問わない
--   offered: { 名前, ファイル, テキスト, 出るもの }。S は文を作るひな形（if）、E は式を包むひな形（static_cast、C# は par）
-- 例の無い性質は、テストが個別に確かめる
local M = {}

local MEMBERS = { "begin", "return_value", "resize", "do_work", "shift_if_needed" }

---@class examples.PostfixRule
---@field [1] string 番号
---@field [2] string 性質
---@field expanded? table[]
---@field offered? string[][]

-- stylua: ignore
---@type examples.PostfixRule[]
M.rules = {
  {
    "P1",
    "e.t と打って Tab か Enter で確定すると、e を含むひな形に置き換わり、最初の欄へカーソルが移る",
    expanded = {
      { "if", "a.cpp", "void f() {␤  |␤}", "ok.if<MENU><Tab>x", "void f() {␤  if (ok) {␤    x|␤  }␤}" },
      { "if by Enter", "a.cpp", "void f() {␤  |␤}", "ok.if<MENU><CR>x", "void f() {␤  if (ok) {␤    x|␤  }␤}" },
      { "part of the name", "a.cpp", "void f() {␤  |␤}", "ok.whi<MENU><Tab>x", "void f() {␤  while (ok) {␤    x|␤  }␤}" },
      { "var", "a.cpp", "void f() {␤  |␤}", "g(1).var<MENU><Tab>x<Tab>y", "void f() {␤  auto x = g(1);y|␤}" },
      { "foreach", "a.cpp", "void f() {␤  |␤}", "xs.foreach<MENU><Tab><Tab>x<Tab>y", "void f() {␤  for (auto &&x : xs) {␤    y|␤  }␤}" },
      { "static_cast", "a.cpp", "void f() {␤  g(|);␤}", "a.static_cast<MENU><Tab>int<Tab>y", "void f() {␤  g(static_cast<int>(a)y|);␤}" },
      { "C", "a.c", "void f(void) {␤  |␤}", "ok.if<MENU><Tab>x", "void f(void) {␤  if (ok) {␤    x|␤  }␤}" },
      { "C#", "a.cs", "class A {␤    void F() {␤        |␤    }␤}", "ok.if<MENU><Tab>x", "class A {␤    void F() {␤        if (ok)␤        {␤            x|␤        }␤    }␤}" },
      { "C# var", "a.cs", "class A {␤    void F() {␤        |␤    }␤}", "G(1).var<MENU><Tab>x<Tab>", "class A {␤    void F() {␤        var x = G(1);|␤    }␤}" },
      { "C# for", "a.cs", "class A {␤    void F() {␤        |␤    }␤}", "xs.for<MENU><Tab>k<Tab>Count<Tab>x", "class A {␤    void F() {␤        for (var k = 0; k < xs.Count; k++)␤        {␤            x|␤        }␤    }␤}" },
      { "after a number", "a.cpp", "void f() {␤  |␤}", "a > 0.if<MENU><Tab>x", "void f() {␤  if (a > 0) {␤    x|␤  }␤}" },
      { "after a real number", "a.cpp", "void f() {␤  |␤}", "a <lt> 1.5.wh<MENU><Tab>x", "void f() {␤  while (a < 1.5) {␤    x|␤  }␤}" },
      { "after a name with a digit", "a.cpp", "void f() {␤  |␤}", "a1.i<MENU><Tab>x", "void f() {␤  if (a1) {␤    x|␤  }␤}" },
      { "C# after a number", "a.cs", "class A {␤    void F() {␤        |␤    }␤}", "a > 0.if<MENU><Tab>x", "class A {␤    void F() {␤        if (a > 0)␤        {␤            x|␤        }␤    }␤}" },
    },
  },
  {
    "P2",
    "文を作るひな形（if、return、var など）は、文の先頭からの式の全体を受け取る。式を包むひな形（static_cast など）は、. の結び付く最も小さい式を受け取る",
    expanded = {
      { "whole expression", "a.cpp", "void f() {␤  |␤}", "a == b.if<MENU><Tab>", "void f() {␤  if (a == b) {␤    |␤  }␤}" },
      { "multiplication", "a.cpp", "void f() {␤  |␤}", "a * b.return<MENU><Tab>", "void f() {␤  return a * b;|␤}" },
      { "negation of an operand", "a.cpp", "void f() {␤  |␤}", "ok.else<MENU><Tab>", "void f() {␤  if (!ok) {␤    |␤  }␤}" },
      { "negation of an expression", "a.cpp", "void f() {␤  |␤}", "a == b.else<MENU><Tab>", "void f() {␤  if (!(a == b)) {␤    |␤  }␤}" },
      { "parentheses", "a.cpp", "void f() {␤  |␤}", "(a + b).return<MENU><Tab>", "void f() {␤  return a + b;|␤}" },
      { "smallest expression", "a.cpp", "void f() {␤  int x = |;␤}", "a + b.c().static_cast<MENU><Tab>int", "void f() {␤  int x = a + static_cast<int|>(b.c());␤}" },
      { "pointer chain", "a.cpp", "void f() {␤  |␤}", "this->a[0].b().if<MENU><Tab>", "void f() {␤  if (this->a[0].b()) {␤    |␤  }␤}" },
      { "type", "a.cpp", "void f() {␤  auto x = |;␤}", "std::vector<lt>int>.make_shared<MENU><Tab>", "void f() {␤  auto x = std::make_shared<std::vector<int>>(|);␤}" },
      { "C# whole expression", "a.cs", "class A {␤    void F() {␤        |␤    }␤}", "a && b.return<MENU><Tab>", "class A {␤    void F() {␤        return a && b;|␤    }␤}" },
    },
  },
  {
    "P3",
    "文を作るひな形は、式がそれだけで 1 つの文になる場所でだけ候補に出る",
    offered = {
      { "statement", "a.cpp", "void f() {␤  ok.|␤}", "SE" },
      { "after a label", "a.cpp", "void f() {␤  switch (a) {␤  case 1:␤    ok.|␤  }␤}", "SE" },
      { "body of an if", "a.cpp", "void f() {␤  if (a)␤    ok.|␤}", "SE" },
      { "in try", "a.cpp", "void f() {␤  try {␤    ok.|␤  } catch (...) {␤  }␤}", "SE" },
      { "in catch", "a.cpp", "void f() {␤  try {␤  } catch (...) {␤    ok.|␤  }␤}", "SE" },
      { "under #if", "a.cpp", "void f() {␤#if A␤  ok.|␤#endif␤}", "SE" },
      { "in a lambda", "a.cpp", "void f() {␤  g([this] {␤    ok.|␤  });␤}", "SE" },
      { "in a method", "a.cpp", "class A : public B {␤public:␤  void f() {␤    ok.|␤  }␤};", "SE" },
      { "before a statement", "a.cpp", "void f() {␤  ok.|␤  g();␤}", "SE" },
      { "argument", "a.cpp", "void f() {␤  g(ok.|);␤}", "E" },
      { "unclosed argument", "a.cpp", "void f() {␤  g(ok.|␤}", "E" },
      { "initializer", "a.cpp", "void f() {␤  auto x = ok.|␤}", "E" },
      { "braced initializer", "a.cpp", "void f() {␤  T x{ok.|};␤}", "E" },
      { "right side of an assignment", "a.cpp", "void f() {␤  x = ok.|␤}", "E" },
      { "return", "a.cpp", "void f() {␤  return ok.|␤}", "E" },
      { "left operand", "a.cpp", "void f() {␤  ok.| + 1;␤}", "E" },
      { "condition", "a.cpp", "void f() {␤  if (ok.|) {}␤}", "E" },
      { "field initializer", "a.cpp", "class A {␤  int x = ok.|␤};", "E" },
      { "braces in an argument", "a.cpp", "void f() {␤  g({a, ok.|});␤}", "E" },
      { "braced return", "a.cpp", "void f() {␤  return {ok.|};␤}", "E" },
      { "whole line before a semicolon", "a.cpp", "void f() {␤  a = b;␤  ok.| ;␤}", "SE" },
      { "for header", "a.cpp", "void f() {␤  for (ok.|; a; b) {}␤}", "E" },
      { "before a semicolon", "a.cpp", "void f() {␤  ok.|;␤}", "SE" },
      { "argument before a semicolon", "a.cpp", "void f() {␤  auto x = ok.|;␤}", "E" },
      { "in a namespace", "a.cpp", "namespace a {␤  ok.|␤}", "E" },
      { "at the top", "a.cpp", "ok.|", "E" },
      { "in a class", "a.cpp", "class A {␤  ok.|␤};", "" },
      { "C# statement", "a.cs", "class A {␤    void F() {␤        ok.|␤    }␤}", "SE" },
      { "C# in try", "a.cs", "class A {␤    void F() {␤        try␤        {␤            ok.|␤        }␤        catch (Exception e)␤        {␤        }␤    }␤}", "SE", },
      { "C# in catch", "a.cs", "class A {␤    void F() {␤        try␤        {␤        }␤        catch (Exception e)␤        {␤            ok.|␤        }␤    }␤}", "SE", },
      { "C# under #if", "a.cs", "class A {␤    void F() {␤#if UNITY_EDITOR␤        ok.|␤#endif␤    }␤}", "SE", },
      { "C# argument", "a.cs", "class A {␤    void F() {␤        G(ok.|);␤    }␤}", "E" },
      { "C# initializer", "a.cs", "class A {␤    void F() {␤        var x = ok.|␤    }␤}", "E" },
      { "C# object initializer", "a.cs", "class A {␤    void F() {␤        var x = new T { Y = ok.| };␤    }␤}", "E", },
      { "C# lambda", "a.cs", "class A {␤    void F() {␤        G(() => {␤            ok.|␤        });␤    }␤}", "SE", },
      { "C# collection initializer", "a.cs", "class A {␤    void F() {␤        var x = new L { ok.| };␤    }␤}", "E", },
      { "C# expression body", "a.cs", "class A {␤    bool F() => ok.|␤}", "E" },
      { "C# declaration", "a.cs", "class A {␤    void F() {␤        int x = ok.|;␤    }␤}", "E" },
    },
  },
  {
    "P4",
    "文字列、コメント、#include、-> と :: の後、表の無い filetype では候補に出ない。数値の直後では、2 文字打つまで出ない",
    expanded = {
      { "float suffix", "a.cpp", "void f() {␤  g(0|);␤}", ".f<CR>x", "void f() {␤  g(0.f␤    x|);␤}" },
    },
    offered = {
      { "string", "a.cpp", 'void f() {␤  g("ok.|");␤}', "" },
      { "line comment", "a.cpp", "void f() {␤  // ok.|␤}", "" },
      { "block comment", "a.cpp", "void f() {␤  /* ok.| */␤}", "" },
      { "open comment", "a.cpp", "void f() {␤  /* ok.|␤}", "" },
      { "include", "a.cpp", "#include <ok.|>", "" },
      { "number", "a.cpp", "void f() {␤  a > 1.|␤}", "" },
      { "arrow", "a.cpp", "void f() {␤  p->|␤}", "" },
      { "scope", "a.cpp", "void f() {␤  std::|␤}", "" },
      { "no expression", "a.cpp", "void f() {␤  .|␤}", "" },
      { "variadic", "a.cpp", "void f(int a, ...|) {}", "" },
      { "C# using", "a.cs", "using System.|", "" },
      { "C# namespace", "a.cs", "namespace A.|", "" },
      { "C# number", "a.cs", "class A {␤    void F() {␤        G(1.|);␤    }␤}", "" },
      { "C# comment", "a.cs", "class A {␤    /// ok.|␤    void F() {}␤}", "" },
      { "Lua", "a.lua", "ok.|", "" },
    },
  },
  {
    "P5",
    "打った文字がメンバーの名前の先頭と一致する間は、メンバーが先に並ぶ。サーバーの応答より先には出ない",
    expanded = {
      { "member first", "a.cpp", "void f() {␤  |␤}", "v.re<MENU><Tab>", "void f() {␤  v.resize|␤}", members = { "resize" } },
      { "member that starts with the whole name", "a.cpp", "void f() {␤  |␤}", "v.do<MENU><Tab>", "void f() {␤  v.do_work|␤}", members = MEMBERS },
      { "C# member in another case", "a.cs", "class A {␤    void F() {␤        |␤    }␤}", "v.re<MENU><Tab>", "class A {␤    void F() {␤        v.Resize|␤    }␤}", members = { "Resize" } },
    },
  },
  {
    "P6",
    "打った文字がひな形の名前と同じで、それで始まるメンバーが無ければ、ひな形が先頭に並ぶ",
    expanded = {
      { "loose match loses to the name", "a.cpp", "void f() {␤  |␤}", "v.if<MENU><Tab>", "void f() {␤  if (v) {␤    |␤  }␤}", members = MEMBERS },
      { "C# member in another case loses to the name", "a.cs", "class A {␤    void F() {␤        |␤    }␤}", "v.var<MENU><Tab>x", "class A {␤    void F() {␤        var x| = v;␤    }␤}", members = { "Variance" } },
      { "word in the buffer loses to the name", "a.cpp", "void f() {␤  if (a) {}␤  |␤}", "ok.if<MENU><Tab>", "void f() {␤  if (a) {}␤  if (ok) {␤    |␤  }␤}" },
    },
  },
  {
    "P7",
    "カーソルの直後に ; があれば、文を作るひな形は ; を重ねない",
    expanded = {
      { "var before a semicolon", "a.cpp", "void f() {␤  g(1)|;␤}", ".var<MENU><Tab>x<Tab>", "void f() {␤  auto x = g(1);|␤}" },
      { "if before a semicolon", "a.cpp", "void f() {␤  ok|;␤}", ".if<MENU><Tab>", "void f() {␤  if (ok) {␤    |␤  }␤}" },
      { "no semicolon to remove", "a.cpp", "void f() {␤  ok| // why;␤}", ".return<MENU><Tab>", "void f() {␤  return ok;| // why;␤}" },
    },
  },
  {
    "P8",
    "置き換えるのは、式と .t だけ。前後の文字と、式の中の改行と字下げは変わらない",
    expanded = {
      { "multiple lines", "a.cpp", "void f() {␤  g(a,␤    b)|␤}", ".var<MENU><Tab>x", "void f() {␤  auto x| = g(a,␤    b);␤}" },
      { "multiple lines in a template", "a.cpp", "void f() {␤    g(a,␤      b)|␤}", ".if<MENU><Tab>", "void f() {␤    if (g(a,␤      b)) {␤      |␤    }␤}" },
      { "method chain", "a.cpp", "void f() {␤  a␤    .b()␤    |␤}", ".return<MENU><Tab>", "void f() {␤  return a␤    .b();|␤}" },
      { "characters special to snippets", "a.cpp", "void f() {␤  |␤}", [[g("$1 \}").return<MENU><Tab>]], [[void f() {␤  return g("$1 \}");|␤}]] },
      { "wide characters", "a.cpp", "void f() {␤  |␤}", 'g("あ").return<MENU><Tab>', 'void f() {␤  return g("あ");|␤}' },
      { "statement on the left", "a.cpp", "void f() {␤  h(); |␤}", "ok.return<MENU><Tab>", "void f() {␤  h(); return ok;|␤}" },
      { "lambda on one line", "a.cpp", "void f() {␤  g([] { | });␤}", "ok.return<MENU><Tab>", "void f() {␤  g([] { return ok;| });␤}" },
    },
  },
  {
    "P9",
    "文法に合う式に、文法に合う場所でどのひな形を使っても、構文の誤りは生じない。宣言を作る var は { } の中の文、2 つの値を作る beg は引数の並びで使う",
  },
  {
    "P10",
    "挿入モードを抜けた後の u で、挿入の前に戻る",
    expanded = {
      { "undo", "a.cpp", "void f() {␤  |␤}", "ok.if<MENU><Tab>x<Esc>uuu", "void f() {␤  ␤}" },
    },
  },
  {
    "P11",
    ". の後では、ふつうのスニペットは候補に出ない",
  },
}

return M
