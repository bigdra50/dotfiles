-- 括弧と ; の自動入力（lua/config/pairs.lua）の性質と、それを示す例
-- scripts/nvim-pairs-test.lua が例をすべて流し、<leader>?（lua/config/help.lua）が今の filetype の例を出す
--
-- 例の打つ前と打った後の | はカーソル（行に | を含む例は ¦）、␤ は改行。打つ文字は、挿入モードで 1 文字ずつ送る
--   typed: { filetype, 打つ前, 打つ文字, 打った後 }
--   completed: { サーバーが返す候補, 打つ前, 候補を出すために打つ文字, 続けて打つキー, 打った後, ft = 既定は cpp }。<WAIT> は応答を待つ
--   styled: { 設定ファイルの名前, その中身, filetype, 打つ前, 打つ文字, 打った後 }
-- 例の無い性質は、テストが個別に確かめる
local M = {}

--- clangd が返す関数の候補。args があれば、確定したときに仮の引数として選択される
local function func(label, returns, args)
  local text = ("%s(%s)"):format(label, args and ("${1:%s}"):format(args) or "")
  return { label = label, kind = 2, detail = returns, sortText = label, insertText = text, insertTextFormat = 2 }
end
local STOP, RUN, SIZE = func("stop", "void"), func("run", "void", "int n"), func("size", "int")
local RAW = func("raw", "void *")
local POINTER = { label = "hook", kind = 5, detail = "void (*)(int)", insertText = "hook", insertTextFormat = 1 }
local ADDRESS = { label = "run", kind = 2, detail = "void", insertText = "run", insertTextFormat = 1 }
local TEMPLATE =
  { label = "cast", kind = 2, detail = "void", insertText = "cast<${1:class U}>()", insertTextFormat = 2 }
local OVERRIDE = { label = "ovr", kind = 2, insertText = "void ovr(int) override", insertTextFormat = 1 }

--- clangd が、多重定義を 1 件にまとめて返す候補。returns は、引数ヒントに出る戻り値の型
local function overloads(returns, delay)
  local signatures = vim.tbl_map(function(result)
    return { label = ("post(std::function<void () -> int> a, T b = T()) -> %s"):format(result) }
  end, returns)
  local item = { label = "post", kind = 2, detail = ("[%d overloads]"):format(#returns), sortText = "post" }
  return vim.tbl_extend("error", item, {
    insertText = "post($0)",
    insertTextFormat = 2,
    signatures = signatures,
    delay = delay,
  })
end
local SFINAE = "typename std::enable_if_t<is_message<T>::value && std::is_same<T, M>::value>"
local POST = overloads({ "void", SFINAE, "__pstl::__enable_if_execution_policy<E, void>" })
local INSERT = overloads({ "void", "iterator" })
local ASSIGN = overloads({ "void", "std::enable_if_t<is_message<T>::value, int>" })
local LATE = overloads({ "void", "void" }, 400)

function M.body(statement)
  return "void f() {␤  " .. statement .. "␤  int y;␤}"
end
local body = M.body

-- ament_clang_format（ROS 2）の字下げの幅
local AMENT = { "BasedOnStyle: Google", "ConstructorInitializerIndentWidth: 0", "ContinuationIndentWidth: 2" }

-- テストが、u で戻ることを確かめるときに使う
M.items = { STOP = STOP, POST = POST }

---@class examples.PairsRule
---@field [1] string 番号
---@field [2] string 性質
---@field typed? string[][]
---@field completed? table[]
---@field styled? table[]

-- stylua: ignore
---@type examples.PairsRule[]
M.rules = {
  {
    "S1",
    "文の終わりにある閉じ括弧の手前で ; を打つと、閉じ括弧をすべて越えた先に入る。値の並びの } も越える",
    typed = {
      { "cpp", "foo(1|)", ";", "foo(1);|" },
      { "cpp", "foo(bar(1|))", ";", "foo(bar(1));|" },
      { "cpp", "a[0|]", ";", "a[0];|" },
      { "cpp", "void f() {␤  std::vector<int> v{foo(1|)}␤  int y = 1;␤}", ";", "void f() {␤  std::vector<int> v{foo(1)};|␤  int y = 1;␤}" },
      { "cpp", "Foo x{bar(1|)}␤int y;", ";", "Foo x{bar(1)};|␤int y;" },
      { "cpp", "void f() {␤  g(Opt{.a = h(2|)})␤}", ";", "void f() {␤  g(Opt{.a = h(2)});|␤}" },
      { "cpp", "void f() {␤  g({1, h(2|)})␤  int y;␤}", ";", "void f() {␤  g({1, h(2)});|␤  int y;␤}" },
      { "cpp", "void f() {␤  return {1, g(2|)}␤}", ";", "void f() {␤  return {1, g(2)};|␤}" },
      { "cpp", "void f() {␤  foo(a,␤      b|)␤}", ";", "void f() {␤  foo(a,␤      b);|␤}" },
      { "cpp", "enum A { X, Y| }", ";", "enum A { X, Y };|" },
      { "cs", "class A { void F() {␤  var a = new B { C = D(1|) }␤  int y;␤} }", ";", "class A { void F() {␤  var a = new B { C = D(1) };|␤  int y;␤} }" },
      { "cs", "class A { void F() {␤  var b = new B(new C { D = E(1|) })␤} }", ";", "class A { void F() {␤  var b = new B(new C { D = E(1) });|␤} }" },
      { "cs", "class A { void F() {␤  var a = b switch { 1 => D(1|) }␤ int y;␤} }", ";", "class A { void F() {␤  var a = b switch { 1 => D(1) };|␤ int y;␤} }" },
      { "cs", "class A { void F() {␤  var b = new B(1) { D = E(1|) }␤} }", ";", "class A { void F() {␤  var b = new B(1) { D = E(1) };|␤} }" },
      { "rust", "fn f() {␤  let a = B { c: d(1|) }␤  let y = 1;␤}", ";", "fn f() {␤  let a = B { c: d(1) };|␤  let y = 1;␤}" },
      { "rust", "use a::{b, c|}␤fn f() {}", ";", "use a::{b, c};|␤fn f() {}" },
      { "typescript", "const a = { b: c(1|) }␤const y = 1;", ";", "const a = { b: c(1) };|␤const y = 1;" },
      { "typescript", "import { a, b|}␤", ";", "import { a, b};|␤" },
      { "rust", "fn f() {␤  let a = [0; 3|]␤}", ";", "fn f() {␤  let a = [0; 3];|␤}" },
      { "rust", "fn f() {␤  let a = b[i|]␤}", ";", "fn f() {␤  let a = b[i];|␤}" },
      { "cpp", "class N {␤public:␤  N()␤  {␤    for (;;) {␤      x = {1, g(2|)}␤      b();␤    }␤  }␤};", ";", "class N {␤public:␤  N()␤  {␤    for (;;) {␤      x = {1, g(2)};|␤      b();␤    }␤  }␤};" },
      { "cs", "namespace N␤{␤  class A␤  {␤    void F()␤    {␤      var a =␤        new B { C = D(1|) }␤      int y;␤    }␤  }␤}", ";", "namespace N␤{␤  class A␤  {␤    void F()␤    {␤      var a =␤        new B { C = D(1) };|␤      int y;␤    }␤  }␤}" },
      { "cpp", "std::vector<P> v{␤    {1, 2},␤    {3, f(4|)}}", ";", "std::vector<P> v{␤    {1, 2},␤    {3, f(4)}};|" },
      { "cpp", "foo(1|) // x", ";", "foo(1);| // x" },
      { "cpp", 'foo("あ"|)', ";", 'foo("あ");|' },
    },
  },
  {
    "S2",
    "文が並ぶブロックの } は越えない",
    typed = {
      { "cpp", "int main() {␤  std::thread t([&]␤  {␤    x = \"}\"; foo(1|) })␤}", ";", "int main() {␤  std::thread t([&]␤  {␤    x = \"}\"; foo(1);| })␤}" },
      { "cpp", "void f() { foo(1|) }", ";", "void f() { foo(1);| }" },
      { "cpp", "void f() {␤  auto f = [] { foo(1|) }␤  int y;␤}", ";", "void f() {␤  auto f = [] { foo(1);| }␤  int y;␤}" },
      { "cpp", "void f() {␤  timer_ = create_wall_timer(1s, [this] { on_timer(a|) })␤  int y;␤}", ";", "void f() {␤  timer_ = create_wall_timer(1s, [this] { on_timer(a);| })␤  int y;␤}" },
      { "cpp", "void f() {␤  if (a) { foo(1|) }␤}", ";", "void f() {␤  if (a) { foo(1);| }␤}" },
      { "cpp", "struct A { int x| };", ";", "struct A { int x;| };" },
      { "cpp", "void f() {␤  auto g = [] { return B{f(1|)} }␤}", ";", "void f() {␤  auto g = [] { return B{f(1)};| }␤}" },
      { "cpp", "void f() {␤  do { g(1|) } while (0);␤}", ";", "void f() {␤  do { g(1);| } while (0);␤}" },
      { "cpp", "int main() {␤  run([](int a) { foo(a|) })␤}", ";", "int main() {␤  run([](int a) { foo(a);| })␤}" },
      { "cpp", "int main() {␤  run([](int a) -> int { return foo(a|) })␤}", ";", "int main() {␤  run([](int a) -> int { return foo(a);| })␤}" },
      { "cs", "class A { void F() {␤  Run(() => { Foo(1|) })␤} }", ";", "class A { void F() {␤  Run(() => { Foo(1);| })␤} }" },
      { "cs", "class A { int X { get { return F(1|) } } }", ";", "class A { int X { get { return F(1);| } } }" },
      { "cs", "class A { void F() { Foo(1|) } }", ";", "class A { void F() { Foo(1);| } }" },
      { "cs", "class A { void F() {␤  foreach (var a in b) { Foo(1|) }␤} }", ";", "class A { void F() {␤  foreach (var a in b) { Foo(1);| }␤} }" },
      { "cs", "class A { int X { get| } }", ";", "class A { int X { get;| } }" },
      { "cs", "class A { void F() {␤  if (b) { Foo(1|) }␤} }", ";", "class A { void F() {␤  if (b) { Foo(1);| }␤} }" },
      { "cs", "class A { void F() {␤  Run(x => { x.Foo(1|) })␤} }", ";", "class A { void F() {␤  Run(x => { x.Foo(1);| })␤} }" },
      { "rust", "fn f() {␤  run(|| { foo(1¦) })␤}", ";", "fn f() {␤  run(|| { foo(1);¦ })␤}" },
      { "rust", "fn f() {␤  let a = if b { c(1|) } else { 2 };␤}", ";", "fn f() {␤  let a = if b { c(1);| } else { 2 };␤}" },
      { "typescript", "run(() => { foo(1|) })", ";", "run(() => { foo(1);| })" },
      { "typescript", "type A = { x: number| }", ";", "type A = { x: number;| }" },
      { "typescript", "function f() { foo(1|) }", ";", "function f() { foo(1);| }" },
    },
  },
  {
    "S3",
    "文字列、コメント、for の ( )、Rust の [値; 個数] の中と、閉じ括弧の後ろに別の式が続く場所では、その場に入る",
    typed = {
      { "cpp", "for (int i = 0|)", ";", "for (int i = 0;|)" },
      { "cpp", "for (int i = f(0|))", ";", "for (int i = f(0);|)" },
      { "cpp", "for (;|)", ";", "for (;;|)" },
      { "cpp", 'foo("a|")', ";", 'foo("a;|")' },
      { "cpp", "// foo(a|)", ";", "// foo(a;|)" },
      { "cpp", "foo(1|) + 2", ";", "foo(1;|) + 2" },
      { "cpp", "foo(|1)", ";", "foo(;|1)" },
      { "cpp", "int a|", ";", "int a;|" },
      { "rust", "fn f() {␤  let a = [0|]␤}", ";", "fn f() {␤  let a = [0;|]␤}" },
      { "rust", "fn f() {␤  let a = vec![0|]␤}", ";", "fn f() {␤  let a = vec![0;|]␤}" },
      { "cpp", "foo(あ|い)", ";", "foo(あ;|い)" },
    },
  },
  {
    "S4",
    "すでに ; があれば、越えるだけで重ねない",
    typed = {
      { "cpp", "foo(1|);", ";", "foo(1);|" },
      { "cpp", "foo()|;", ";", "foo();|" },
    },
  },
  {
    "S5",
    "対象の filetype でなければ、; はその場に入る",
    typed = {
      { "python", "foo(1|)", ";", "foo(1;|)" },
      { "lua", "foo(1|)", ";", "foo(1;|)" },
      { "", "foo(1|)", ";", "foo(1;|)" },
      { "go", "foo(1|)", ";", "foo(1;|)" },
    },
  },
  {
    "S6",
    ". は ; の移動ごと繰り返し、u の 1 回で ; を打つ前の挿入より前へは戻らない",
  },
  {
    "A1",
    "型引数などの < は > を補い、> を打つと越える。不等号とシフトと演算子の名前では補わない",
    typed = {
      { "cpp", "std::vector|", "<", "std::vector<|>" },
      { "cpp", "std::vector|", "<int>", "std::vector<int>|" },
      { "cpp", "std::map|", "<int, std::vector<int>> m;", "std::map<int, std::vector<int>> m;|" },
      { "cpp", "template |", "<typename T>", "template <typename T>|" },
      { "cpp", "#include |", "<vector>", "#include <vector>|" },
      { "cpp", "static_cast|", "<int>(x);", "static_cast<int>(x);|" },
      { "cpp", "pub_ = create_publisher|", "<A>(1);", "pub_ = create_publisher<A>(1);|" },
      { "cpp", "std::shared_ptr|", "<Foo> a;", "std::shared_ptr<Foo> a;|" },
      { "cpp", "std::function|", "<int(int)> f;", "std::function<int(int)> f;|" },
      { "cpp", "std::enable_if_t<sizeof(decltype(p|)", "->x))>", "std::enable_if_t<sizeof(decltype(p->x))>|" },
      { "cpp", "for (int i = 0; i|)", "<n", "for (int i = 0; i<n|)" },
      { "cpp", "int n = 1;␤bool b = n|", "<3;", "int n = 1;␤bool b = n<3;|" },
      { "cpp", "if (a |)", "< b", "if (a < b|)" },
      { "cpp", "std::cout|", "<<x;", "std::cout<<x;|" },
      { "cpp", "std::cout |", "<< x;", "std::cout << x;|" },
      { "cpp", "bool operator|", "<(int a);", "bool operator<(int a);|" },
      { "cpp", "if (k|)", "<=3", "if (k<=3|)" },
      { "cpp", "if (k|)", "< 3", "if (k< 3|)" },
      { "cpp", "x = MAX|", "<3", "x = MAX<3|" },
      { "cpp", "// vector|", "<", "// vector<|" },
      { "cpp", "x = 1|", "<2", "x = 1<2|" },
      { "cpp", "f(a, Foo|)", "<int>", "f(a, Foo<int>|)" },
      { "cs", "List|", "<int> a;", "List<int> a;|" },
      { "cs", "var a = GetComponent|", "<Foo>();", "var a = GetComponent<Foo>();|" },
      { "cs", "var a = root.Q|", "<Label>();", "var a = root.Q<Label>();|" },
      { "cs", "if (count|)", "<3", "if (count<3|)" },
      { "cs", "Dictionary|", "<string, List<int>> a", "Dictionary<string, List<int>> a|" },
      { "cs", "Func|", "<int, int> f = x => x;", "Func<int, int> f = x => x;|" },
      { "rust", "let a: Vec|", "<i32>", "let a: Vec<i32>|" },
      { "rust", 'let a = "1".parse::|', "<i32>()", 'let a = "1".parse::<i32>()|' },
      { "rust", "if a|", "<b", "if a<b|" },
      { "rust", "impl|", "<'a> Foo", "impl<'a> Foo|" },
      { "rust", "fn foo|", "<T>()", "fn foo<T>()|" },
      { "typescript", "const a: Array|", "<string>", "const a: Array<string>|" },
      { "typescript", "useState|", "<number>(0)", "useState<number>(0)|" },
      { "typescript", "let i = 0␤while (i|)", "<n", "let i = 0␤while (i<n|)" },
      { "typescript", "const a: Array|", "<() => void>", "const a: Array<() => void>|" },
      { "typescriptreact", "const a: Array|", "<string>", "const a: Array<string>|" },
      { "typescriptreact", "const a = |", "<div>", "const a = <div>|</div>" },
      { "html", "|", "<div>", "<div>|</div>" },
      { "python", "a|", "<b", "a<b|" },
      { "go", "a|", "<b", "a<b|" },
      { "html", "a|", "<", "a<|" },
    },
  },
  {
    "B1",
    "複数行の呼び出しの最後の行でも、( [ { の相手を補う。相手の無い閉じ括弧の前では補わない",
    typed = {
      { "cpp", "foo(a,␤    bar|);", "(", "foo(a,␤    bar(|));" },
      { "cpp", "foo(a,␤    Bar|});", "{", "foo(a,␤    Bar{|});" },
      { "cpp", "f({a,␤    Bar|});", "{", "f({a,␤    Bar{|}});" },
      { "cpp", "foo(bar|)", "(", "foo(bar(|))" },
      { "cpp", "foo|)", "(", "foo(|)" },
      { "cpp", "foo|);", "(1)", "foo(1)|;" },
      { "cpp", "foo(a,␤    b|);", ")", "foo(a,␤    b)|;" },
      { "cpp", "foo|bar", "(", "foo(|bar" },
      { "cpp", "foo(a[|])", "(", "foo(a[(|)])" },
      { "cpp", "foo(a,␤    bar(1|))", ")", "foo(a,␤    bar(1)|)" },
    },
  },
  {
    "B2",
    "C と C++ の class などの { は }; を補い、<BS> は補ったものをまとめて消す",
    typed = {
      { "cpp", "class A |", "{", "class A {|};" },
      { "cpp", "class A : public B |", "{\r", "class A : public B {␤  |␤};" },
      { "cpp", "enum class A : int |", "{X}", "enum class A : int {X}|;" },
      { "cpp", "template <typename T> struct A |", "{", "template <typename T> struct A {|};" },
      { "cpp", "class A␤|", "{", "class A␤{|};" },
      { "cpp", "struct A a = |", "{", "struct A a = {|}" },
      { "cpp", "int a[] = {|};", "\b", "int a[] = |;" },
      { "cpp", "x = {|}", "{", "x = {{|}}" },
      { "cpp", "std::vector<|>", "\b", "std::vector|" },
      { "cpp", "std::vector<|> a; int b;", "int>", "std::vector<int>| a; int b;" },
      { "cpp", "void f() |", "{", "void f() {|}" },
      { "cpp", "struct A f() |", "{", "struct A f() {|}" },
      { "cs", "class A |", "{", "class A {|}" },
      { "cpp", "namespace n |", "{", "namespace n {|}" },
      { "cpp", "if (a) |", "{", "if (a) {|}" },
      { "cpp", "class A |", "{\b", "class A |" },
      { "cpp", "class A |", "{};", "class A {};|" },
    },
  },
  {
    "V1",
    "C++ で、値を返さない関数を補完で確定すると、その呼び出しだけで文になる場所では、末尾に ; も入る",
    completed = {
      { { STOP }, body("|"), "sto", "<CR>", body("stop();|") },
      { { STOP }, body("|"), "sto", "<Tab>", body("stop();|") },
      { { STOP }, body("|"), "stop", "<Tab>", body("stop();|") },
      { { RUN }, body("|"), "ru", "<CR>5", body("run(5|);") },
      { { RUN }, body("|"), "ru", "<CR>5<Tab>", body("run(5);|") },
      { { TEMPLATE }, body("t.|"), "cas", "<CR>int", body("t.cast<int|>();") },
      { { STOP }, body("t.|"), "sto", "<CR>", body("t.stop();|") },
      { { STOP }, body("a->b(1)[2].|"), "sto", "<CR>", body("a->b(1)[2].stop();|") },
      { { STOP }, body("ns::T::|"), "sto", "<CR>", body("ns::T::stop();|") },
      { { STOP }, body("t.|op"), "st", "<Tab>", body("t.stop();|") },
      { { STOP }, body("if (x) |"), "sto", "<CR>", body("if (x) stop();|") },
      { { STOP }, body("if (x) a(); else |"), "sto", "<CR>", body("if (x) a(); else stop();|") },
      { { STOP }, body("if (x)␤    |"), "sto", "<CR>", body("if (x)␤    stop();|") },
      { { STOP }, body("for (int i = 0; i < 3; ++i) |"), "sto", "<CR>", body("for (int i = 0; i < 3; ++i) stop();|") },
      { { STOP }, body("for (auto &i : v) i.|"), "sto", "<CR>", body("for (auto &i : v) i.stop();|") },
      { { STOP }, body("while (x) |"), "sto", "<CR>", body("while (x) stop();|") },
      { { STOP }, body("switch (x) {␤  case 1:␤    |␤  }"), "sto", "<CR>", body("switch (x) {␤  case 1:␤    stop();|␤  }") },
      { { STOP }, body("run(1s, [this] { | });"), "sto", "<CR>", body("run(1s, [this] { stop();| });") },
      { { STOP }, body("run([this]() {|});"), "sto", "<CR>", body("run([this]() {stop();|});") },
      { { STOP }, body("run([this]() {␤    |␤  });"), "sto", "<CR>", body("run([this]() {␤    stop();|␤  });") },
      { { STOP }, body("a(); |"), "sto", "<CR>", body("a(); stop();|") },
      { { STOP }, body("| // c"), "sto", "<CR>", body("stop();| // c") },
      { { STOP }, body('a("あ"); |'), "sto", "<CR>", body('a("あ"); stop();|') },
      { { STOP }, "struct S : T {␤  void g() { | }␤};", "sto", "<CR>", "struct S : T {␤  void g() { stop();| }␤};" },
      { { STOP }, "struct S : T {␤  S() : T(1) {␤    |␤  }␤  int a;␤};", "sto", "<CR>", "struct S : T {␤  S() : T(1) {␤    stop();|␤  }␤  int a;␤};" },
      { { STOP }, body("try {␤    |␤  }"), "sto", "<CR>", body("try {␤    stop();|␤  }") },
      { { STOP }, body("try { a(); } catch (const E &e) { | }"), "sto", "<CR>", body("try { a(); } catch (const E &e) { stop();| }") },
      { { STOP }, body("#ifdef A␤  |␤#endif"), "sto", "<CR>", body("#ifdef A␤  stop();|␤#endif") },
      { { STOP }, body("#ifdef A␤  a();␤#else␤  |␤#endif"), "sto", "<CR>", body("#ifdef A␤  a();␤#else␤  stop();|␤#endif") },
      { { func("zeta", "int"), func("zoom", "void") }, body("|"), "z", "<C-n><CR>", body("zoom();|") },
      { { func("yeta", "int"), func("yoom", "void", "int n") }, body("|"), "y", "<C-n><CR>5<Tab>", body("yoom(5);|") },
    },
  },
  {
    "V2",
    "引数、代入の右辺、return、条件、宣言、class の本体、関数の外では、V1 の ; は入らない",
    completed = {
      { { STOP }, body("g(|);"), "sto", "<CR>", body("g(stop()|);") },
      { { STOP }, body("g(1, |)"), "sto", "<CR>", body("g(1, stop()|)") },
      { { STOP }, body("CHECK(|);"), "sto", "<CR>", body("CHECK(stop()|);") },
      { { STOP }, body("a(), |"), "sto", "<CR>", body("a(), stop()|") },
      { { STOP }, body("auto x = |"), "sto", "<CR>", body("auto x = stop()|") },
      { { STOP }, body("x = a +␤    |"), "sto", "<CR>", body("x = a +␤    stop()|") },
      { { STOP }, body("T t{|};"), "sto", "<CR>", body("T t{stop()|};") },
      { { STOP }, body("return |"), "sto", "<CR>", body("return stop()|") },
      { { STOP }, body("x ? |"), "sto", "<CR>", body("x ? stop()|") },
      { { STOP }, body("x ? a() : |"), "sto", "<CR>", body("x ? a() : stop()|") },
      { { STOP }, body("for (;; |) {}"), "sto", "<CR>", body("for (;; stop()|) {}") },
      { { STOP }, body("if (|) {}"), "sto", "<CR>", body("if (stop()|) {}") },
      { { STOP }, body("int |"), "sto", "<CR>", body("int stop()|") },
      { { STOP }, "void T::|", "sto", "<CR>", "void T::stop()|" },
      { { STOP }, "|", "sto", "<CR>", "stop()|" },
      { { STOP }, "struct S : T {␤  |␤};", "sto", "<CR>", "struct S : T {␤  stop()|␤};" },
      { { STOP }, "struct S : T {␤  void |␤};", "sto", "<CR>", "struct S : T {␤  void stop()|␤};" },
      { { OVERRIDE }, "struct S : T {␤  |␤};", "ov", "<CR>", "struct S : T {␤  void ovr(int) override|␤};" },
      { { STOP }, body("try { g(|); }"), "sto", "<CR>", body("try { g(stop()|); }") },
      { { STOP }, body("#ifdef A␤  T t{|};"), "sto", "<CR>", body("#ifdef A␤  T t{stop()|};") },
    },
  },
  {
    "V3",
    "値を返す関数、関数のアドレス、C++ 以外では、V1 の ; は入らない",
    completed = {
      { { SIZE }, body("|"), "siz", "<CR>", body("size()|") },
      { { RAW }, body("|"), "ra", "<CR>", body("raw()|") },
      { { POINTER }, body("t.|"), "hoo", "<CR>", body("t.hook|") },
      { { ADDRESS }, body("auto p = &T::|"), "ru", "<CR>", body("auto p = &T::run|") },
      { { func("weta", "void"), func("woom", "int") }, body("|"), "w", "<C-n><CR>", body("woom()|") },
      { { STOP }, "|", "sto", "<CR>", "stop()|", ft = "conf" },
    },
  },
  {
    "V4",
    "カーソルの右に、空白、}、コメントのほかの文字があれば、V1 の ; は入らない",
    completed = {
      { { STOP }, body("|;"), "sto", "<CR>", body("stop()|;") },
      { { STOP }, body("| + 1;"), "sto", "<CR>", body("stop()| + 1;") },
    },
  },
  {
    "V5",
    "V1 の ; の直後に打った ; は、1 つだけ無視する。挿入モードを抜けた後は無視しない",
    completed = {
      { { STOP }, body("|"), "sto", "<CR>;", body("stop();|") },
      { { STOP }, body("|"), "sto", "<CR>;;", body("stop();;|") },
      { { RUN }, body("|"), "ru", "<CR>5;", body("run(5);|") },
      { { RUN }, body("|"), "ru", "<CR>5<Tab>;", body("run(5);|") },
      { { STOP }, body("|"), "sto", "<CR><Esc>a;", body("stop();;|") },
      { { STOP }, body("|"), "sto", "<CR><CR>a;", body("stop();␤  a;|") },
    },
  },
  {
    "V6",
    "多重定義を 1 件にまとめた候補では、どの定義も値を返さないときだけ、確定の直後に V1 の ; が入る。応答を待つ間に打った文字と、カーソルの左右の文字は変わらない",
    completed = {
      { { POST }, body("|"), "pos", "<CR>", body("post(|);") },
      { { POST }, body("t->|"), "pos", "<CR>a;", body("t->post(a);|") },
      { { POST }, body("t.|"), "pos", "<CR>a);", body("t.post(a);|") },
      { { POST }, body("run([this] { | });"), "pos", "<CR>a", body("run([this] { post(a|); });") },
      { { INSERT }, body("|"), "pos", "<CR>", body("post(|)") },
      { { ASSIGN }, body("|"), "pos", "<CR>", body("post(|)") },
      { { POST }, body("auto x = |"), "pos", "<CR>", body("auto x = post(|)") },
      { { POST }, body("|;"), "pos", "<CR>", body("post(|);") },
      { { POST }, body("g(|);"), "pos", "<CR>", body("g(post(|));") },
      { { LATE }, body("|"), "pos", "<CR>ab<WAIT>c", body("post(abc|);") },
      { { LATE }, body("|"), "pos", "<CR>a;<WAIT>", body("post(a);|") },
      { { LATE }, body("|"), "pos", "<CR>a)<WAIT>", body("post(a);|") },
      { { LATE }, body("|"), "pos", "<CR>a)<WAIT>;", body("post(a);|") },
      { { LATE }, body("|"), "pos", "<CR>a).b<WAIT>", body("post(a).b|") },
      { { LATE }, body("|"), "pos", "<CR>a<Esc><WAIT>", body("post(|a)") },
      { { LATE }, body("|"), "pos", "<CR>a, g(1)<WAIT>", body("post(a, g(1)|);") },
    },
  },
  {
    "E1",
    "行コメントの末尾の Enter では、次の行にコメントの記号が入らない。コメントの途中の Enter と、/// や --- では入る",
    typed = {
      { "cpp", "void f() {␤  a(); // b|␤}", "\rx", "void f() {␤  a(); // b␤  x|␤}" },
      { "cpp", "void f() {␤  // あ|␤}", "\rx", "void f() {␤  // あ␤  x|␤}" },
      { "cpp", "if (a) { // b|␤}", "\rx", "if (a) { // b␤  x|␤}" },
      { "cpp", "// a| b", "\r", "// a␤// |b" },
      { "cpp", "/// a|", "\rx", "/// a␤/// x|" },
      { "cpp", "/*␤ * a|␤ */", "\rx", "/*␤ * a␤ * x|␤ */" },
      { "cpp", 'f("// a|', "\rx", 'f("// a␤  x|' },
      { "cpp", "// a|", "\rb\rc", "// a␤b␤c|" },
      { "cpp", "// a|", "\r/// b\rc", "// a␤/// b␤/// c|" },
      { "cs", "// a|", "\rx", "// a␤x|" },
      { "cs", "/// a|", "\rx", "/// a␤/// x|" },
      { "rust", "// a|", "\rx", "// a␤x|" },
      { "rust", "//! a|", "\rx", "//! a␤//! x|" },
      { "typescript", "// a|", "\rx", "// a␤x|" },
      { "go", "// a|", "\rx", "// a␤x|" },
      { "lua", "-- a|", "\rx", "-- a␤x|" },
      { "lua", "--- a|", "\rx", "--- a␤--- x|" },
      { "python", "# a|", "\rx", "# a␤x|" },
    },
  },
  {
    "E2",
    "文の後ろの行コメントでは、ノーマルモードの o でも、次の行に記号が入らない。コメントだけの行の o では入る",
  },
  {
    "E3",
    ": を打っても、case、default、アクセス指定子で始まる行のほかでは、字下げが変わらない",
    typed = {
      { "cpp", "void f() {␤  a();␤  |␤}", "std:", "void f() {␤  a();␤  std:|␤}" },
      { "cpp", "class A {␤  void f() {␤    a();␤    |␤  }␤␤  b::C<d::E>::F c;␤};", "std::vec", "class A {␤  void f() {␤    a();␤    std::vec|␤  }␤␤  b::C<d::E>::F c;␤};" },
      { "cpp", "class A {␤  |␤};", "public:", "class A {␤public:|␤};" },
      { "cpp", "void f() {␤  switch (a) {␤  |␤  }␤}", "case A::B:", "void f() {␤  switch (a) {␤  case A::B:|␤  }␤}" },
      { "c", "void f() {␤  a();␤  |␤}", "b ? c :", "void f() {␤  a();␤  b ? c :|␤}" },
      { "cs", "class A {␤  void F() {␤    G(␤      |);␤  }␤}", "name:", "class A {␤  void F() {␤    G(␤      name:|);␤  }␤}" },
      { "cs", "class A {␤  void F() {␤    a();␤    |␤  }␤}", "global::B", "class A {␤  void F() {␤    a();␤    global::B|␤  }␤}" },
    },
  },
  {
    "E4",
    "C と C++ の Enter では、.clang-format が無ければ、次の行が LLVM の字下げになる。呼び出しが書きかけでも変わらない",
    typed = {
      { "cpp", "void f() {␤  a = g<T>(|);␤}", "\r1, 2,\r[this](int b) {\rh(b);", "void f() {␤  a = g<T>(␤      1, 2,␤      [this](int b) {␤        h(b);|␤      });␤}" },
      { "cpp", "void f() {␤  LOG(a(),|);␤}", "\rb.get()->c", "void f() {␤  LOG(a(),␤      b.get()->c|);␤}" },
      { "cpp", "void f() {␤  auto a =|␤}", "\rg();", "void f() {␤  auto a =␤      g();|␤}" },
      { "cpp", "namespace n {|}", "\rint a;", "namespace n {␤int a;|␤}" },
      { "cpp", "void f() {␤  switch (a) {|}␤}", "\rcase 1:\rb();", "void f() {␤  switch (a) {␤  case 1:␤    b();|␤  }␤}" },
      { "cpp", "void f() {␤  switch (a) {␤  case 1: {|}␤  }␤}", "\rb();", "void f() {␤  switch (a) {␤  case 1: {␤    b();|␤  }␤  }␤}" },
      { "cpp", "int|", "\rf();", "int␤f();|" },
      { "cpp", "A::A()|", "\r: a(1) {}", "A::A()␤    : a(1) {}|" },
      { "cpp", "A::A()|", "\r: a(1),\rb(2) {\rc();\rd();", "A::A()␤    : a(1),␤      b(2) {␤  c();␤  d();|␤}" },
      { "cpp", "A::A()␤    : a(1) {␤  b();␤    |", "}", "A::A()␤    : a(1) {␤  b();␤}|" },
      { "cpp", "void f() {␤  g(a,␤    ::b,|);␤}", "\rc", "void f() {␤  g(a,␤    ::b,␤    c|);␤}" },
      { "cpp", "class A {␤  A(int b,␤    int c)|␤};", "\r: a(1) {\rc();", "class A {␤  A(int b,␤    int c)␤      : a(1) {␤    c();|␤  }␤};" },
      { "cpp", "void f() {␤  a = b ? c(1)␤        : d(1,|);␤}", "\re", "void f() {␤  a = b ? c(1)␤        : d(1,␤            e|);␤}" },
      { "cpp", "void f() {␤  if (a &&␤      b) {|}␤}", "\rc();", "void f() {␤  if (a &&␤      b) {␤    c();|␤  }␤}" },
      { "cpp", "void f() {␤  if ((a &&|) || c) {}␤}", "\rb", "void f() {␤  if ((a &&␤       b|) || c) {}␤}" },
    },
  },
  {
    "E5",
    "C と C++ の ( ) の間の Enter では、) はカーソルのすぐ右に残る。ほかの言語では、) は独立した行になる",
    typed = {
      { "cpp", "void f() {␤  g(|);␤}", "\ra);", "void f() {␤  g(␤      a);|␤}" },
      { "cpp", "void f() {␤  g(␤      a␤  |␤}", ");", "void f() {␤  g(␤      a␤  );|␤}" },
      { "c", "void f() {␤  |␤}", "g(\r", "void f() {␤  g(␤      |)␤}" },
      { "typescript", "g(|);", "\r", "g(␤  |␤);" },
      { "rust", "fn f() {␤  g(|);␤}", "\r", "fn f() {␤  g(␤    |␤  );␤}" },
      { "cpp", "int a[] = {|};", "\r", "int a[] = {␤  |␤};" },
      { "c", "void f() {␤  g(a,|);␤}", "\rb", "void f() {␤  g(a,␤    b|);␤}" },
      { "cpp", "class A {␤  A()|␤};", "\r: a(1) {}", "class A {␤  A()␤      : a(1) {}|␤};" },
    },
  },
  {
    "E6",
    "C と C++ では、上の階層の .clang-format に ContinuationIndentWidth と ConstructorInitializerIndentWidth があれば、続きの行と初期化子の並びの字下げに使う",
    styled = {
      { ".clang-format", AMENT, "cpp", "void f() {␤  g(|);␤}", "\r1,\r2", "void f() {␤  g(␤    1,␤    2|);␤}" },
      { ".clang-format", AMENT, "c", "void f() {␤  a =|␤}", "\rb;", "void f() {␤  a =␤    b;|␤}" },
      { ".clang-format", AMENT, "cpp", "A::A()|", "\r: a(1),\rb(2) {\rc();", "A::A()␤: a(1),␤  b(2) {␤  c();|␤}" },
      { "_clang-format", AMENT, "cpp", "void f() {␤  a =|␤}", "\rb;", "void f() {␤  a =␤    b;|␤}" },
      { ".clang-format", { "BasedOnStyle: Mozilla" }, "cpp", "A::A()|", "\r: a(1) {}", "A::A()␤  : a(1) {}|" },
      { ".clang-format", { "BasedOnStyle: Google" }, "cpp", "void f() {␤  a =|␤}", "\rb;", "void f() {␤  a =␤      b;|␤}" },
      { ".clang-format", { "---", "ContinuationIndentWidth:  '2' # a" }, "cpp", "A::A()|", "\r: a(1) {}", "A::A()␤    : a(1) {}|" },
    },
  },
}

return M
