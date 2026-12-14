-- 対になる括弧と ; の自動入力（lua/config/pairs.lua）の性質を確かめる。実行: nvim -l scripts/nvim-pairs-test.lua
--
-- 性質（打つ文字は、挿入モードで 1 文字ずつ送る）
--   S1 文の終わりにある閉じ括弧の手前で ; を打つと、閉じ括弧をすべて越えた先に入る。値の並びの } も越える
--   S2 文が並ぶブロックの } は越えない
--   S3 文字列、コメント、for の ( )、Rust の [値; 個数] の中と、閉じ括弧の後ろに別の式が続く場所では、その場に入る
--   S4 すでに ; があれば、越えるだけで重ねない
--   S5 対象の filetype でなければ、; はその場に入る
--   S6 . は ; の移動ごと繰り返し、u の 1 回で ; を打つ前の挿入より前へは戻らない
--   A1 型引数などの < は > を補い、> を打つと越える。不等号とシフトと演算子の名前では補わない
--   B1 複数行の呼び出しの最後の行でも、( [ { の相手を補う。相手の無い閉じ括弧の前では補わない
--   B2 C と C++ の class などの { は }; を補い、<BS> は補ったものをまとめて消す
--   V1 C++ で、値を返さない関数を補完で確定すると、その呼び出しだけで文になる場所では、末尾に ; も入る
--   V2 引数、代入の右辺、return、条件、宣言、class の本体、関数の外では、V1 の ; は入らない
--   V3 値を返す関数、関数のアドレス、C++ 以外では、V1 の ; は入らない
--   V4 カーソルの右に、空白、}、コメントのほかの文字があれば、V1 の ; は入らない
--   V5 V1 の ; の直後に打った ; は、1 つだけ無視する。挿入モードを抜けた後は無視しない
--   V6 多重定義を 1 件にまとめた候補では、どの定義も値を返さないときだけ、確定の直後に V1 の ; が入る。
--      応答を待つ間に打った文字と、カーソルの左右の文字は変わらない
--   E1 行コメントの末尾の Enter では、次の行にコメントの記号が入らない。コメントの途中の Enter と、/// や --- では入る
--   E2 文の後ろの行コメントでは、ノーマルモードの o でも、次の行に記号が入らない。コメントだけの行の o では入る
--   E3 : を打っても、case、default、アクセス指定子で始まる行のほかでは、字下げが変わらない
--   E4 C と C++ の Enter では、.clang-format が無ければ、次の行が LLVM の字下げになる。呼び出しが書きかけでも変わらない
--   E5 C と C++ の ( ) の間の Enter では、) はカーソルのすぐ右に残る。ほかの言語では、) は独立した行になる
--   E6 C と C++ では、上の階層の .clang-format に ContinuationIndentWidth と ConstructorInitializerIndentWidth があれば、
--      続きの行と初期化子の並びの字下げに使う
--
-- 前提: プラグインと、下の言語のパーサーは導入済み。V の候補は、プロセス内の模擬サーバーが clangd と同じ形で返す
local tmp = assert(vim.uv.fs_realpath(vim.fs.dirname(vim.fn.tempname())))

-- { filetype, 打つ前（| がカーソル、␤ は改行）, 打つ文字, 打った後 }。行に | を含む例は ¦ をカーソルにする
-- stylua: ignore
local CASES = {
  -- ; が外へ出る
  { "cpp", "foo(1|)", ";", "foo(1);|" }, { "cpp", "foo(bar(1|))", ";", "foo(bar(1));|" }, { "cpp", "a[0|]", ";", "a[0];|" },
  { "cpp", "void f() {␤  std::vector<int> v{foo(1|)}␤  int y = 1;␤}", ";", "void f() {␤  std::vector<int> v{foo(1)};|␤  int y = 1;␤}" },
  { "cpp", "Foo x{bar(1|)}␤int y;", ";", "Foo x{bar(1)};|␤int y;" }, { "cpp", "void f() {␤  g(Opt{.a = h(2|)})␤}", ";", "void f() {␤  g(Opt{.a = h(2)});|␤}" },
  { "cpp", "void f() {␤  g({1, h(2|)})␤  int y;␤}", ";", "void f() {␤  g({1, h(2)});|␤  int y;␤}" }, { "cpp", "void f() {␤  return {1, g(2|)}␤}", ";", "void f() {␤  return {1, g(2)};|␤}" },
  { "cpp", "void f() {␤  foo(a,␤      b|)␤}", ";", "void f() {␤  foo(a,␤      b);|␤}" }, { "cpp", "enum A { X, Y| }", ";", "enum A { X, Y };|" },
  { "cs", "class A { void F() {␤  var a = new B { C = D(1|) }␤  int y;␤} }", ";", "class A { void F() {␤  var a = new B { C = D(1) };|␤  int y;␤} }" },
  { "cs", "class A { void F() {␤  var b = new B(new C { D = E(1|) })␤} }", ";", "class A { void F() {␤  var b = new B(new C { D = E(1) });|␤} }" },
  { "cs", "class A { void F() {␤  var a = b switch { 1 => D(1|) }␤ int y;␤} }", ";", "class A { void F() {␤  var a = b switch { 1 => D(1) };|␤ int y;␤} }" },
  { "cs", "class A { void F() {␤  var b = new B(1) { D = E(1|) }␤} }", ";", "class A { void F() {␤  var b = new B(1) { D = E(1) };|␤} }" },
  { "rust", "fn f() {␤  let a = B { c: d(1|) }␤  let y = 1;␤}", ";", "fn f() {␤  let a = B { c: d(1) };|␤  let y = 1;␤}" }, { "rust", "use a::{b, c|}␤fn f() {}", ";", "use a::{b, c};|␤fn f() {}" },
  { "typescript", "const a = { b: c(1|) }␤const y = 1;", ";", "const a = { b: c(1) };|␤const y = 1;" }, { "typescript", "import { a, b|}␤", ";", "import { a, b};|␤" },
  { "rust", "fn f() {␤  let a = [0; 3|]␤}", ";", "fn f() {␤  let a = [0; 3];|␤}" }, { "rust", "fn f() {␤  let a = b[i|]␤}", ";", "fn f() {␤  let a = b[i];|␤}" },
  { "cpp", "class N {␤public:␤  N()␤  {␤    for (;;) {␤      x = {1, g(2|)}␤      b();␤    }␤  }␤};", ";", "class N {␤public:␤  N()␤  {␤    for (;;) {␤      x = {1, g(2)};|␤      b();␤    }␤  }␤};" },
  { "cs", "namespace N␤{␤  class A␤  {␤    void F()␤    {␤      var a =␤        new B { C = D(1|) }␤      int y;␤    }␤  }␤}", ";", "namespace N␤{␤  class A␤  {␤    void F()␤    {␤      var a =␤        new B { C = D(1) };|␤      int y;␤    }␤  }␤}" },
  { "cpp", "std::vector<P> v{␤    {1, 2},␤    {3, f(4|)}}", ";", "std::vector<P> v{␤    {1, 2},␤    {3, f(4)}};|" },
  -- ; がブロックの中に残る
  { "cpp", "int main() {␤  std::thread t([&]␤  {␤    x = \"}\"; foo(1|) })␤}", ";", "int main() {␤  std::thread t([&]␤  {␤    x = \"}\"; foo(1);| })␤}" },
  { "cpp", "void f() { foo(1|) }", ";", "void f() { foo(1);| }" }, { "cpp", "void f() {␤  auto f = [] { foo(1|) }␤  int y;␤}", ";", "void f() {␤  auto f = [] { foo(1);| }␤  int y;␤}" },
  { "cpp", "void f() {␤  timer_ = create_wall_timer(1s, [this] { on_timer(a|) })␤  int y;␤}", ";", "void f() {␤  timer_ = create_wall_timer(1s, [this] { on_timer(a);| })␤  int y;␤}" },
  { "cpp", "void f() {␤  if (a) { foo(1|) }␤}", ";", "void f() {␤  if (a) { foo(1);| }␤}" }, { "cpp", "struct A { int x| };", ";", "struct A { int x;| };" }, { "cpp", "void f() {␤  auto g = [] { return B{f(1|)} }␤}", ";", "void f() {␤  auto g = [] { return B{f(1)};| }␤}" },
  { "cpp", "void f() {␤  do { g(1|) } while (0);␤}", ";", "void f() {␤  do { g(1);| } while (0);␤}" }, { "cpp", "int main() {␤  run([](int a) { foo(a|) })␤}", ";", "int main() {␤  run([](int a) { foo(a);| })␤}" },
  { "cpp", "int main() {␤  run([](int a) -> int { return foo(a|) })␤}", ";", "int main() {␤  run([](int a) -> int { return foo(a);| })␤}" },
  { "cs", "class A { void F() {␤  Run(() => { Foo(1|) })␤} }", ";", "class A { void F() {␤  Run(() => { Foo(1);| })␤} }" }, { "cs", "class A { int X { get { return F(1|) } } }", ";", "class A { int X { get { return F(1);| } } }" },
  { "cs", "class A { void F() { Foo(1|) } }", ";", "class A { void F() { Foo(1);| } }" }, { "cs", "class A { void F() {␤  foreach (var a in b) { Foo(1|) }␤} }", ";", "class A { void F() {␤  foreach (var a in b) { Foo(1);| }␤} }" }, { "cs", "class A { int X { get| } }", ";", "class A { int X { get;| } }" },
  { "cs", "class A { void F() {␤  if (b) { Foo(1|) }␤} }", ";", "class A { void F() {␤  if (b) { Foo(1);| }␤} }" }, { "cs", "class A { void F() {␤  Run(x => { x.Foo(1|) })␤} }", ";", "class A { void F() {␤  Run(x => { x.Foo(1);| })␤} }" },
  { "rust", "fn f() {␤  run(|| { foo(1¦) })␤}", ";", "fn f() {␤  run(|| { foo(1);¦ })␤}" }, { "rust", "fn f() {␤  let a = if b { c(1|) } else { 2 };␤}", ";", "fn f() {␤  let a = if b { c(1);| } else { 2 };␤}" },
  { "typescript", "run(() => { foo(1|) })", ";", "run(() => { foo(1);| })" }, { "typescript", "type A = { x: number| }", ";", "type A = { x: number;| }" }, { "typescript", "function f() { foo(1|) }", ";", "function f() { foo(1);| }" },
  -- ; がその場に入る
  { "cpp", "for (int i = 0|)", ";", "for (int i = 0;|)" }, { "cpp", "for (int i = f(0|))", ";", "for (int i = f(0);|)" }, { "cpp", "for (;|)", ";", "for (;;|)" },
  { "cpp", 'foo("a|")', ";", 'foo("a;|")' }, { "cpp", "// foo(a|)", ";", "// foo(a;|)" }, { "cpp", "foo(1|) + 2", ";", "foo(1;|) + 2" }, { "cpp", "foo(|1)", ";", "foo(;|1)" }, { "cpp", "int a|", ";", "int a;|" },
  { "rust", "fn f() {␤  let a = [0|]␤}", ";", "fn f() {␤  let a = [0;|]␤}" }, { "rust", "fn f() {␤  let a = vec![0|]␤}", ";", "fn f() {␤  let a = vec![0;|]␤}" },
  { "python", "foo(1|)", ";", "foo(1;|)" }, { "lua", "foo(1|)", ";", "foo(1;|)" }, { "", "foo(1|)", ";", "foo(1;|)" }, { "go", "foo(1|)", ";", "foo(1;|)" },
  -- すでにある ; を重ねない
  { "cpp", "foo(1|);", ";", "foo(1);|" }, { "cpp", "foo()|;", ";", "foo();|" }, { "cpp", "foo(1|) // x", ";", "foo(1);| // x" }, { "cpp", "foo(あ|い)", ";", "foo(あ;|い)" }, { "cpp", 'foo("あ"|)', ";", 'foo("あ");|' },
  -- <
  { "cpp", "std::vector|", "<", "std::vector<|>" }, { "cpp", "std::vector|", "<int>", "std::vector<int>|" }, { "cpp", "std::map|", "<int, std::vector<int>> m;", "std::map<int, std::vector<int>> m;|" },
  { "cpp", "template |", "<typename T>", "template <typename T>|" }, { "cpp", "#include |", "<vector>", "#include <vector>|" }, { "cpp", "static_cast|", "<int>(x);", "static_cast<int>(x);|" }, { "cpp", "pub_ = create_publisher|", "<A>(1);", "pub_ = create_publisher<A>(1);|" },
  { "cpp", "std::shared_ptr|", "<Foo> a;", "std::shared_ptr<Foo> a;|" }, { "cpp", "std::function|", "<int(int)> f;", "std::function<int(int)> f;|" }, { "cpp", "std::enable_if_t<sizeof(decltype(p|)", "->x))>", "std::enable_if_t<sizeof(decltype(p->x))>|" },
  { "cpp", "for (int i = 0; i|)", "<n", "for (int i = 0; i<n|)" }, { "cpp", "int n = 1;␤bool b = n|", "<3;", "int n = 1;␤bool b = n<3;|" }, { "cpp", "if (a |)", "< b", "if (a < b|)" }, { "cpp", "std::cout|", "<<x;", "std::cout<<x;|" }, { "cpp", "std::cout |", "<< x;", "std::cout << x;|" },
  { "cpp", "bool operator|", "<(int a);", "bool operator<(int a);|" }, { "cpp", "if (k|)", "<=3", "if (k<=3|)" }, { "cpp", "if (k|)", "< 3", "if (k< 3|)" }, { "cpp", "x = MAX|", "<3", "x = MAX<3|" }, { "cpp", "// vector|", "<", "// vector<|" }, { "cpp", "x = 1|", "<2", "x = 1<2|" }, { "cpp", "f(a, Foo|)", "<int>", "f(a, Foo<int>|)" },
  { "cs", "List|", "<int> a;", "List<int> a;|" }, { "cs", "var a = GetComponent|", "<Foo>();", "var a = GetComponent<Foo>();|" }, { "cs", "var a = root.Q|", "<Label>();", "var a = root.Q<Label>();|" }, { "cs", "if (count|)", "<3", "if (count<3|)" }, { "cs", "Dictionary|", "<string, List<int>> a", "Dictionary<string, List<int>> a|" }, { "cs", "Func|", "<int, int> f = x => x;", "Func<int, int> f = x => x;|" },
  { "rust", "let a: Vec|", "<i32>", "let a: Vec<i32>|" }, { "rust", 'let a = "1".parse::|', "<i32>()", 'let a = "1".parse::<i32>()|' }, { "rust", "if a|", "<b", "if a<b|" }, { "rust", "impl|", "<'a> Foo", "impl<'a> Foo|" }, { "rust", "fn foo|", "<T>()", "fn foo<T>()|" },
  { "typescript", "const a: Array|", "<string>", "const a: Array<string>|" }, { "typescript", "useState|", "<number>(0)", "useState<number>(0)|" }, { "typescript", "let i = 0␤while (i|)", "<n", "let i = 0␤while (i<n|)" }, { "typescript", "const a: Array|", "<() => void>", "const a: Array<() => void>|" },
  { "typescriptreact", "const a: Array|", "<string>", "const a: Array<string>|" }, { "typescriptreact", "const a = |", "<div>", "const a = <div>|</div>" }, { "html", "|", "<div>", "<div>|</div>" },
  { "python", "a|", "<b", "a<b|" }, { "go", "a|", "<b", "a<b|" }, { "html", "a|", "<", "a<|" },
  -- ( { [
  { "cpp", "foo(a,␤    bar|);", "(", "foo(a,␤    bar(|));" }, { "cpp", "foo(a,␤    Bar|});", "{", "foo(a,␤    Bar{|});" }, { "cpp", "f({a,␤    Bar|});", "{", "f({a,␤    Bar{|}});" }, { "cpp", "foo(bar|)", "(", "foo(bar(|))" }, { "cpp", "foo|)", "(", "foo(|)" },
  { "cpp", "foo|);", "(1)", "foo(1)|;" }, { "cpp", "foo(a,␤    b|);", ")", "foo(a,␤    b)|;" }, { "cpp", "foo|bar", "(", "foo(|bar" }, { "cpp", "foo(a[|])", "(", "foo(a[(|)])" }, { "cpp", "foo(a,␤    bar(1|))", ")", "foo(a,␤    bar(1)|)" },
  -- class と struct の };
  { "cpp", "class A |", "{", "class A {|};" }, { "cpp", "class A : public B |", "{\r", "class A : public B {␤  |␤};" }, { "cpp", "enum class A : int |", "{X}", "enum class A : int {X}|;" }, { "cpp", "template <typename T> struct A |", "{", "template <typename T> struct A {|};" }, { "cpp", "class A␤|", "{", "class A␤{|};" },
  { "cpp", "struct A a = |", "{", "struct A a = {|}" }, { "cpp", "int a[] = {|};", "\b", "int a[] = |;" }, { "cpp", "x = {|}", "{", "x = {{|}}" }, { "cpp", "std::vector<|>", "\b", "std::vector|" }, { "cpp", "std::vector<|> a; int b;", "int>", "std::vector<int>| a; int b;" }, { "cpp", "void f() |", "{", "void f() {|}" }, { "cpp", "struct A f() |", "{", "struct A f() {|}" }, { "cs", "class A |", "{", "class A {|}" }, { "cpp", "namespace n |", "{", "namespace n {|}" }, { "cpp", "if (a) |", "{", "if (a) {|}" }, { "cpp", "class A |", "{\b", "class A |" }, { "cpp", "class A |", "{};", "class A {};|" },
  -- E1
  { "cpp", "void f() {␤  a(); // b|␤}", "\rx", "void f() {␤  a(); // b␤  x|␤}" }, { "cpp", "void f() {␤  // あ|␤}", "\rx", "void f() {␤  // あ␤  x|␤}" }, { "cpp", "if (a) { // b|␤}", "\rx", "if (a) { // b␤  x|␤}" }, { "cpp", "// a| b", "\r", "// a␤// |b" },
  { "cpp", "/// a|", "\rx", "/// a␤/// x|" }, { "cpp", "/*␤ * a|␤ */", "\rx", "/*␤ * a␤ * x|␤ */" }, { "cpp", 'f("// a|', "\rx", 'f("// a␤  x|' }, { "cpp", "// a|", "\rb\rc", "// a␤b␤c|" }, { "cpp", "// a|", "\r/// b\rc", "// a␤/// b␤/// c|" },
  { "cs", "// a|", "\rx", "// a␤x|" }, { "cs", "/// a|", "\rx", "/// a␤/// x|" }, { "rust", "// a|", "\rx", "// a␤x|" }, { "rust", "//! a|", "\rx", "//! a␤//! x|" }, { "typescript", "// a|", "\rx", "// a␤x|" }, { "go", "// a|", "\rx", "// a␤x|" },
  { "lua", "-- a|", "\rx", "-- a␤x|" }, { "lua", "--- a|", "\rx", "--- a␤--- x|" }, { "python", "# a|", "\rx", "# a␤x|" },
  -- E3
  { "cpp", "void f() {␤  a();␤  |␤}", "std:", "void f() {␤  a();␤  std:|␤}" }, { "cpp", "class A {␤  void f() {␤    a();␤    |␤  }␤␤  b::C<d::E>::F c;␤};", "std::vec", "class A {␤  void f() {␤    a();␤    std::vec|␤  }␤␤  b::C<d::E>::F c;␤};" },
  { "cpp", "class A {␤  |␤};", "public:", "class A {␤public:|␤};" }, { "cpp", "void f() {␤  switch (a) {␤  |␤  }␤}", "case A::B:", "void f() {␤  switch (a) {␤  case A::B:|␤  }␤}" }, { "c", "void f() {␤  a();␤  |␤}", "b ? c :", "void f() {␤  a();␤  b ? c :|␤}" },
  { "cs", "class A {␤  void F() {␤    G(␤      |);␤  }␤}", "name:", "class A {␤  void F() {␤    G(␤      name:|);␤  }␤}" }, { "cs", "class A {␤  void F() {␤    a();␤    |␤  }␤}", "global::B", "class A {␤  void F() {␤    a();␤    global::B|␤  }␤}" },
  -- E4
  { "cpp", "void f() {␤  a = g<T>(|);␤}", "\r1, 2,\r[this](int b) {\rh(b);", "void f() {␤  a = g<T>(␤      1, 2,␤      [this](int b) {␤        h(b);|␤      });␤}" }, { "cpp", "void f() {␤  LOG(a(),|);␤}", "\rb.get()->c", "void f() {␤  LOG(a(),␤      b.get()->c|);␤}" },
  { "cpp", "void f() {␤  auto a =|␤}", "\rg();", "void f() {␤  auto a =␤      g();|␤}" }, { "cpp", "namespace n {|}", "\rint a;", "namespace n {␤int a;|␤}" }, { "cpp", "void f() {␤  switch (a) {|}␤}", "\rcase 1:\rb();", "void f() {␤  switch (a) {␤  case 1:␤    b();|␤  }␤}" },
  { "cpp", "void f() {␤  switch (a) {␤  case 1: {|}␤  }␤}", "\rb();", "void f() {␤  switch (a) {␤  case 1: {␤    b();|␤  }␤  }␤}" }, { "cpp", "int|", "\rf();", "int␤f();|" }, { "cpp", "A::A()|", "\r: a(1) {}", "A::A()␤    : a(1) {}|" },
  { "cpp", "A::A()|", "\r: a(1),\rb(2) {\rc();\rd();", "A::A()␤    : a(1),␤      b(2) {␤  c();␤  d();|␤}" }, { "cpp", "A::A()␤    : a(1) {␤  b();␤    |", "}", "A::A()␤    : a(1) {␤  b();␤}|" }, { "cpp", "void f() {␤  g(a,␤    ::b,|);␤}", "\rc", "void f() {␤  g(a,␤    ::b,␤    c|);␤}" },
  { "cpp", "class A {␤  A(int b,␤    int c)|␤};", "\r: a(1) {\rc();", "class A {␤  A(int b,␤    int c)␤      : a(1) {␤    c();|␤  }␤};" },
  { "cpp", "void f() {␤  a = b ? c(1)␤        : d(1,|);␤}", "\re", "void f() {␤  a = b ? c(1)␤        : d(1,␤            e|);␤}" }, { "cpp", "void f() {␤  if (a &&␤      b) {|}␤}", "\rc();", "void f() {␤  if (a &&␤      b) {␤    c();|␤  }␤}" },
  { "cpp", "void f() {␤  if ((a &&|) || c) {}␤}", "\rb", "void f() {␤  if ((a &&␤       b|) || c) {}␤}" },
  -- E5
  { "cpp", "void f() {␤  g(|);␤}", "\ra);", "void f() {␤  g(␤      a);|␤}" }, { "cpp", "void f() {␤  g(␤      a␤  |␤}", ");", "void f() {␤  g(␤      a␤  );|␤}" }, { "c", "void f() {␤  |␤}", "g(\r", "void f() {␤  g(␤      |)␤}" },
  { "typescript", "g(|);", "\r", "g(␤  |␤);" }, { "rust", "fn f() {␤  g(|);␤}", "\r", "fn f() {␤  g(␤    |␤  );␤}" }, { "cpp", "int a[] = {|};", "\r", "int a[] = {␤  |␤};" },
  { "c", "void f() {␤  g(a,|);␤}", "\rb", "void f() {␤  g(a,␤    b|);␤}" }, { "cpp", "class A {␤  A()|␤};", "\r: a(1) {}", "class A {␤  A()␤      : a(1) {}|␤};" },
}

-- 乱数で作った入れ子の式。閉じ括弧で終わる
math.randomseed(20261214)
local function pick(list)
  return list[math.random(#list)]
end
--- @param depth integer 呼ぶたびに減るので、必ず止まる
local function expression(depth)
  if depth == 0 then
    return pick({ "a", "1", '"s;)"', "b.c", "x + 1" })
  end
  local inner = expression(depth - 1)
  return pick({ "f(%s)", "g(1, %s)", "v[%s]", "T{%s}", "T{1, %s}", "h({%s, 2})", "std::max(%s, 3)" }):gsub(
    "%%s",
    function()
      return inner
    end
  )
end
for i = 1, 60 do
  local value = expression(math.random(1, 4))
  while not value:find("^[%w_:]*[%(%[{]") do
    value = expression(math.random(1, 4))
  end
  local open, close = value:match("^(.-)([%)%]}]*)$")
  local frame = ({
    { "void f() {␤  auto x = ", "␤  int y;␤}" }, -- S1
    { "void f() {␤  run([this] { auto x = ", " })␤  int y;␤}" }, -- S2
    { "struct S {␤  int x = ", "␤  int y;␤};" }, -- S1
  })[i % 3 + 1]
  table.insert(
    CASES,
    { "cpp", frame[1] .. open .. "|" .. close .. frame[2], ";", frame[1] .. value .. ";|" .. frame[2] }
  )
end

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

local function body(statement)
  return "void f() {␤  " .. statement .. "␤  int y;␤}"
end

-- { サーバーが返す候補, 打つ前, 候補を出すために打つ文字, 続けて打つキー, 打った後, ft = 既定は cpp }
-- stylua: ignore
local COMPLETED = {
  -- V1
  { { STOP }, body("|"), "sto", "<CR>", body("stop();|") }, { { STOP }, body("|"), "sto", "<Tab>", body("stop();|") }, { { STOP }, body("|"), "stop", "<Tab>", body("stop();|") },
  { { RUN }, body("|"), "ru", "<CR>5", body("run(5|);") }, { { RUN }, body("|"), "ru", "<CR>5<Tab>", body("run(5);|") }, { { TEMPLATE }, body("t.|"), "cas", "<CR>int", body("t.cast<int|>();") },
  { { STOP }, body("t.|"), "sto", "<CR>", body("t.stop();|") }, { { STOP }, body("a->b(1)[2].|"), "sto", "<CR>", body("a->b(1)[2].stop();|") }, { { STOP }, body("ns::T::|"), "sto", "<CR>", body("ns::T::stop();|") }, { { STOP }, body("t.|op"), "st", "<Tab>", body("t.stop();|") },
  { { STOP }, body("if (x) |"), "sto", "<CR>", body("if (x) stop();|") }, { { STOP }, body("if (x) a(); else |"), "sto", "<CR>", body("if (x) a(); else stop();|") }, { { STOP }, body("if (x)␤    |"), "sto", "<CR>", body("if (x)␤    stop();|") },
  { { STOP }, body("for (int i = 0; i < 3; ++i) |"), "sto", "<CR>", body("for (int i = 0; i < 3; ++i) stop();|") }, { { STOP }, body("for (auto &i : v) i.|"), "sto", "<CR>", body("for (auto &i : v) i.stop();|") }, { { STOP }, body("while (x) |"), "sto", "<CR>", body("while (x) stop();|") },
  { { STOP }, body("switch (x) {␤  case 1:␤    |␤  }"), "sto", "<CR>", body("switch (x) {␤  case 1:␤    stop();|␤  }") },
  { { STOP }, body("run(1s, [this] { | });"), "sto", "<CR>", body("run(1s, [this] { stop();| });") }, { { STOP }, body("run([this]() {|});"), "sto", "<CR>", body("run([this]() {stop();|});") }, { { STOP }, body("run([this]() {␤    |␤  });"), "sto", "<CR>", body("run([this]() {␤    stop();|␤  });") },
  { { STOP }, body("a(); |"), "sto", "<CR>", body("a(); stop();|") }, { { STOP }, body("| // c"), "sto", "<CR>", body("stop();| // c") }, { { STOP }, body('a("あ"); |'), "sto", "<CR>", body('a("あ"); stop();|') },
  { { STOP }, "struct S : T {␤  void g() { | }␤};", "sto", "<CR>", "struct S : T {␤  void g() { stop();| }␤};" }, { { STOP }, "struct S : T {␤  S() : T(1) {␤    |␤  }␤  int a;␤};", "sto", "<CR>", "struct S : T {␤  S() : T(1) {␤    stop();|␤  }␤  int a;␤};" },
  { { STOP }, body("try {␤    |␤  }"), "sto", "<CR>", body("try {␤    stop();|␤  }") }, { { STOP }, body("try { a(); } catch (const E &e) { | }"), "sto", "<CR>", body("try { a(); } catch (const E &e) { stop();| }") },
  { { STOP }, body("#ifdef A␤  |␤#endif"), "sto", "<CR>", body("#ifdef A␤  stop();|␤#endif") }, { { STOP }, body("#ifdef A␤  a();␤#else␤  |␤#endif"), "sto", "<CR>", body("#ifdef A␤  a();␤#else␤  stop();|␤#endif") },
  { { func("zeta", "int"), func("zoom", "void") }, body("|"), "z", "<C-n><CR>", body("zoom();|") }, { { func("yeta", "int"), func("yoom", "void", "int n") }, body("|"), "y", "<C-n><CR>5<Tab>", body("yoom(5);|") },
  -- V2
  { { STOP }, body("g(|);"), "sto", "<CR>", body("g(stop()|);") }, { { STOP }, body("g(1, |)"), "sto", "<CR>", body("g(1, stop()|)") }, { { STOP }, body("CHECK(|);"), "sto", "<CR>", body("CHECK(stop()|);") }, { { STOP }, body("a(), |"), "sto", "<CR>", body("a(), stop()|") },
  { { STOP }, body("auto x = |"), "sto", "<CR>", body("auto x = stop()|") }, { { STOP }, body("x = a +␤    |"), "sto", "<CR>", body("x = a +␤    stop()|") }, { { STOP }, body("T t{|};"), "sto", "<CR>", body("T t{stop()|};") },
  { { STOP }, body("return |"), "sto", "<CR>", body("return stop()|") }, { { STOP }, body("x ? |"), "sto", "<CR>", body("x ? stop()|") }, { { STOP }, body("x ? a() : |"), "sto", "<CR>", body("x ? a() : stop()|") },
  { { STOP }, body("for (;; |) {}"), "sto", "<CR>", body("for (;; stop()|) {}") }, { { STOP }, body("if (|) {}"), "sto", "<CR>", body("if (stop()|) {}") },
  { { STOP }, body("int |"), "sto", "<CR>", body("int stop()|") }, { { STOP }, "void T::|", "sto", "<CR>", "void T::stop()|" }, { { STOP }, "|", "sto", "<CR>", "stop()|" },
  { { STOP }, "struct S : T {␤  |␤};", "sto", "<CR>", "struct S : T {␤  stop()|␤};" }, { { STOP }, "struct S : T {␤  void |␤};", "sto", "<CR>", "struct S : T {␤  void stop()|␤};" }, { { OVERRIDE }, "struct S : T {␤  |␤};", "ov", "<CR>", "struct S : T {␤  void ovr(int) override|␤};" },
  { { STOP }, body("try { g(|); }"), "sto", "<CR>", body("try { g(stop()|); }") }, { { STOP }, body("#ifdef A␤  T t{|};"), "sto", "<CR>", body("#ifdef A␤  T t{stop()|};") },
  -- V3
  { { SIZE }, body("|"), "siz", "<CR>", body("size()|") }, { { RAW }, body("|"), "ra", "<CR>", body("raw()|") }, { { POINTER }, body("t.|"), "hoo", "<CR>", body("t.hook|") }, { { ADDRESS }, body("auto p = &T::|"), "ru", "<CR>", body("auto p = &T::run|") },
  { { func("weta", "void"), func("woom", "int") }, body("|"), "w", "<C-n><CR>", body("woom()|") }, { { STOP }, "|", "sto", "<CR>", "stop()|", ft = "conf" },
  -- V4
  { { STOP }, body("|;"), "sto", "<CR>", body("stop()|;") }, { { STOP }, body("| + 1;"), "sto", "<CR>", body("stop()| + 1;") },
  -- V5
  { { STOP }, body("|"), "sto", "<CR>;", body("stop();|") }, { { STOP }, body("|"), "sto", "<CR>;;", body("stop();;|") }, { { RUN }, body("|"), "ru", "<CR>5;", body("run(5);|") }, { { RUN }, body("|"), "ru", "<CR>5<Tab>;", body("run(5);|") },
  { { STOP }, body("|"), "sto", "<CR><Esc>a;", body("stop();;|") }, { { STOP }, body("|"), "sto", "<CR><CR>a;", body("stop();␤  a;|") },
  -- V6
  { { POST }, body("|"), "pos", "<CR>", body("post(|);") }, { { POST }, body("t->|"), "pos", "<CR>a;", body("t->post(a);|") }, { { POST }, body("t.|"), "pos", "<CR>a);", body("t.post(a);|") }, { { POST }, body("run([this] { | });"), "pos", "<CR>a", body("run([this] { post(a|); });") },
  { { INSERT }, body("|"), "pos", "<CR>", body("post(|)") }, { { ASSIGN }, body("|"), "pos", "<CR>", body("post(|)") }, { { POST }, body("auto x = |"), "pos", "<CR>", body("auto x = post(|)") }, { { POST }, body("|;"), "pos", "<CR>", body("post(|);") }, { { POST }, body("g(|);"), "pos", "<CR>", body("g(post(|));") },
  { { LATE }, body("|"), "pos", "<CR>ab<WAIT>c", body("post(abc|);") }, { { LATE }, body("|"), "pos", "<CR>a;<WAIT>", body("post(a);|") }, { { LATE }, body("|"), "pos", "<CR>a)<WAIT>", body("post(a);|") }, { { LATE }, body("|"), "pos", "<CR>a)<WAIT>;", body("post(a);|") },
  { { LATE }, body("|"), "pos", "<CR>a).b<WAIT>", body("post(a).b|") }, { { LATE }, body("|"), "pos", "<CR>a<Esc><WAIT>", body("post(|a)") }, { { LATE }, body("|"), "pos", "<CR>a, g(1)<WAIT>", body("post(a, g(1)|);") },
}

-- E6。{ 設定ファイルの名前, その中身, filetype, 打つ前, 打つ文字, 打った後 }
local AMENT = { "BasedOnStyle: Google", "ConstructorInitializerIndentWidth: 0", "ContinuationIndentWidth: 2" }
-- stylua: ignore
local STYLED = {
  { ".clang-format", AMENT, "cpp", "void f() {␤  g(|);␤}", "\r1,\r2", "void f() {␤  g(␤    1,␤    2|);␤}" }, { ".clang-format", AMENT, "c", "void f() {␤  a =|␤}", "\rb;", "void f() {␤  a =␤    b;|␤}" },
  { ".clang-format", AMENT, "cpp", "A::A()|", "\r: a(1),\rb(2) {\rc();", "A::A()␤: a(1),␤  b(2) {␤  c();|␤}" }, { "_clang-format", AMENT, "cpp", "void f() {␤  a =|␤}", "\rb;", "void f() {␤  a =␤    b;|␤}" },
  { ".clang-format", { "BasedOnStyle: Mozilla" }, "cpp", "A::A()|", "\r: a(1) {}", "A::A()␤  : a(1) {}|" }, { ".clang-format", { "BasedOnStyle: Google" }, "cpp", "void f() {␤  a =|␤}", "\rb;", "void f() {␤  a =␤      b;|␤}" },
  { ".clang-format", { "---", "ContinuationIndentWidth:  '2' # a" }, "cpp", "A::A()|", "\r: a(1) {}", "A::A()␤    : a(1) {}|" },
}

local chan = vim.fn.jobstart(
  { vim.v.progpath, "--embed", "-n", "-i", "NONE", "--cmd", "let g:auto_session_enabled = v:false" },
  {
    rpc = true,
    cwd = tmp,
    env = {
      XDG_STATE_HOME = tmp .. "/state",
      MISE_STATE_DIR = vim.env.MISE_STATE_DIR or (vim.env.XDG_STATE_HOME or vim.fn.expand("~/.local/state")) .. "/mise",
    },
  }
)
local function req(...)
  return vim.rpcrequest(chan, ...)
end
local function lua(code, ...)
  return req("nvim_exec_lua", code, { ... })
end

--- text の mark の位置にカーソルを置いて、挿入モードにする。items があれば、それを補完の候補に出す。path はバッファの名前
local function open(ft, text, mark, items, path)
  lua(
    [[
    local ft, text, mark, items, path = ...
    vim.snippet.stop()
    vim.cmd("enew!")
    if path then
      vim.api.nvim_buf_set_name(0, path)
    end
    vim.bo.bufhidden = "wipe" -- 数百個たまると、描画が遅れる
    vim.bo.filetype = ft
    vim.bo.shiftwidth, vim.bo.expandtab = 2, true
    vim.b.completion = items ~= false
    vim.v.errmsg = ""
    local lines, pos = vim.split(text, "␤"), nil
    for i, line in ipairs(lines) do
      local at = line:find(mark, 1, true)
      if at and not pos then
        lines[i], pos = line:sub(1, at - 1) .. line:sub(at + #mark), { i, at - 1 }
      end
    end
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    if items then
      _G.serve(items) -- t. の直後で挿入モードに入ると、blink.cmp はすぐに候補を集めるので、その前に付ける
    end
    vim.cmd.startinsert()
    vim.api.nvim_win_set_cursor(0, pos)
  ]],
    ft,
    text,
    mark,
    items or false, -- 途中の nil は、RPC を通ると vim.NIL になる
    path
  )
  vim.wait(60)
end

local KEYS = { ["<"] = "<lt>", ["\r"] = "<CR>", ["\b"] = "<BS>" }
local function typed(text)
  for char in text:gmatch(".") do
    req("nvim_input", KEYS[char] or char)
    vim.wait(12)
  end
  vim.wait(40)
end

local function buffer(mark)
  local lines, pos = req("nvim_buf_get_lines", 0, 0, -1, false), req("nvim_win_get_cursor", 0)
  if mark then
    local line = lines[pos[1]]
    lines[pos[1]] = line:sub(1, pos[2]) .. mark .. line:sub(pos[2] + 1)
  end
  return table.concat(lines, "␤")
end

local passed, failed = 0, 0
local function check(name, want, got)
  if want == got then
    passed = passed + 1
  else
    failed = failed + 1
    io.write(("FAIL %s\n  want %s\n  got  %s\n"):format(name, want, got))
  end
end

lua([[
  package.loaded["mason-tool-installer"] = { run_on_start = function() end } -- ツールを入れ始めないようにする
  vim.lsp.enable = function() end -- 本物の言語サーバーは使わない
]])
req("nvim_ui_attach", 120, 40, { rgb = true })
vim.wait(1500) -- VeryLazy の後まで
req("nvim_input", "i<Esc>")
vim.wait(800) -- InsertEnter で読むプラグインを待つ

for _, case in ipairs(CASES) do
  local ft, before, keys, after = unpack(case)
  local mark = before:find("¦", 1, true) and "¦" or "|"
  open(ft, before, mark)
  typed(keys)
  local name = ("%s: %s + %s"):format(ft, before, vim.inspect(keys))
  check(name, after, buffer(mark) .. req("nvim_get_vvar", "errmsg"))
  req("nvim_input", "<Esc>")
  vim.wait(20)
end

for i, case in ipairs(STYLED) do
  local file, style, ft, before, keys, after = unpack(case)
  local dir = ("%s/style%d"):format(tmp, i)
  vim.fn.mkdir(dir .. "/src", "p")
  vim.fn.writefile(style, dir .. "/" .. file)
  open(ft, before, "|", nil, dir .. "/src/a." .. ft)
  typed(keys)
  check(("E6 %s: %s + %s"):format(table.concat(style, ", "), before, vim.inspect(keys)), after, buffer("|"))
  req("nvim_input", "<Esc>")
  vim.wait(20)
end

-- S6
open("cpp", "|␤", "|")
typed("foo(1;")
req("nvim_input", "<Esc>j0.")
vim.wait(200)
check("S6 dot", "foo(1);␤foo(1);", buffer())
req("nvim_input", "u")
vim.wait(200)
check("S6 undo", "foo(1);␤", buffer())
open("cpp", "foo(1|)", "|")
req("nvim_input", "<C-v>;")
vim.wait(100)
check("S6 literal semicolon", "foo(1;|)", buffer("|"))
req("nvim_input", "<Esc>")
vim.wait(20)

-- E2
open("cpp", "a(); // b|", "|")
req("nvim_input", "<Esc>ox")
vim.wait(100)
check("E2 after a statement", "a(); // b␤x|", buffer("|"))
open("cpp", "// b|", "|")
req("nvim_input", "<Esc>ox")
vim.wait(100)
check("E2 comment line", "// b␤// x|", buffer("|"))
req("nvim_input", "<Esc>")
vim.wait(20)

-- V1〜V6
lua([[
  require("blink.cmp.config").fuzzy.frecency.enabled = false -- 前の例で確定した候補が、先頭に来ないようにする

  --- items を返すサーバーだけを、カレントバッファに付ける
  function _G.serve(items)
    for _, client in ipairs(vim.lsp.get_clients()) do
      client:stop(true)
    end
    local results = {
      initialize = { capabilities = { completionProvider = { triggerCharacters = { ".", ":", ">" } } } },
      ["textDocument/completion"] = { isIncomplete = false, items = items },
      ["textDocument/signatureHelp"] = { signatures = items[1].signatures or {} },
    }
    vim.lsp.start({
      name = "clangd",
      cmd = function(dispatchers)
        return {
          request = function(method, _, callback)
            if method == "initialize" then
              callback(nil, results[method])
            else
              local delay = method == "textDocument/signatureHelp" and items[1].delay or 0
              vim.defer_fn(function() callback(nil, results[method]) end, delay)
            end
            return true, 1
          end,
          notify = function() return true end,
          is_closing = function() return false end,
          terminate = function() dispatchers.on_exit(0, 15) end,
        }
      end,
    }, { reuse_client = function() return false end })
  end
]])
local function wait_menu()
  return vim.wait(5000, function()
    return lua([[return require("blink.cmp").is_menu_visible()]])
  end, 20)
end
for _, case in ipairs(COMPLETED) do
  local items, before, word, keys, after = unpack(case)
  open(case.ft or "cpp", before, "|", items)
  if before:find("[.:>]|") then
    wait_menu() -- . と : で始めた要求の応答より先に次の文字を打つと、blink.cmp は届いた候補を捨てることがある
  end
  typed(word)
  local shown = wait_menu()
  vim.wait(150) -- 候補の並びが決まるまで
  for key in keys:gsub("<[%w-]+>", "\0%0\0"):gmatch("%Z+") do
    if key == "<WAIT>" then
      vim.wait(500)
    elseif key:find("^<") then
      req("nvim_input", key)
      vim.wait(150)
    else
      typed(key)
    end
  end
  local name = ("%s: %s + %s%s"):format(case.ft or "cpp", before, word, keys)
  check(name, after, shown and buffer("|") .. req("nvim_get_vvar", "errmsg") or "no menu")
  req("nvim_input", "<Esc>")
  vim.wait(20)
end

-- V1 で入った ; は、関数の名前と一緒に u の 1 回で消える
open("cpp", body("|"), "|", { STOP })
typed("sto")
wait_menu()
vim.wait(150)
req("nvim_input", "<CR>")
vim.wait(150)
check("V1 before undo", body("stop();|"), buffer("|"))
req("nvim_input", "<Esc>u")
vim.wait(200)
check("V1 undo", body(""), buffer())

-- V6 でも同じ
open("cpp", body("|"), "|", { POST })
typed("pos")
wait_menu()
vim.wait(150)
req("nvim_input", "<CR>")
vim.wait(150)
typed("a")
check("V6 before undo", body("post(a|);"), buffer("|"))
req("nvim_input", "<Esc>u")
vim.wait(200)
check("V6 undo", body(""), buffer())

vim.fn.jobstop(chan)
io.write(("%d passed, %d failed\n"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
