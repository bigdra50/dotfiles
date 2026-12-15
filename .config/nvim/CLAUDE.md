# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

Neovim設定ファイル。
lazy.nvimによるプラグイン管理、LSP/補完/デバッグ機能を備えた開発環境。

## Commands

```bash
# ヘルスチェック（名前ごとに流す。名前の一覧は :checkhealth の補完で出る）
nvim --headless "+Lazy! load all" "+checkhealth lazy" "+sleep 15" "+w! /tmp/health.txt" +qa

# プラグイン更新
nvim --headless "+Lazy sync" +q

# LSPツールのインストール
nvim --headless "+MasonUpdate" +q

# Treesitter パーサーの導入（非同期なので完了を待つ）
nvim --headless "+lua require('config.treesitter').ensure_installed():wait(1800000)" +qa

# 設定の文法チェック
nvim --headless -u init.lua +q
```

## Architecture

### 起動フロー

```
init.lua
  ├── lua/base.lua (基本設定、キーマップ、Leader=Space、Mason のツールを PATH に追加)
  └── lua/config/lazy.lua
        ├── lua/plugins/ui.lua      - カラースキーム、Snacks.nvim（picker、terminal を含む）、Oil、ステータスライン
        ├── lua/plugins/lsp.lua     - 言語をまたぐ LSP、整形、リンター、補完のプラグイン
        ├── lua/plugins/editor.lua  - Treesitter、Git統合、デバッグ
        ├── lua/plugins/ai.lua      - Claude Code IDE統合（claudecode.nvim、外部ターミナル運用）
        ├── lua/config/lang.lua     - lua/plugins/lang/*.lua を集める
        └── lua/config/warmup.lua   - 起動後、操作していない間の先読み
```

### 置き場所

| 置くもの | 場所 |
|---------|------|
| 1 つの言語だけが使うもの（専用プラグイン、言語サーバー、Mason のツール、フォーマッタ、リンター、デバッガ） | `lua/plugins/lang/<言語>.lua` |
| 言語に依らないプラグインの定義、読み込みの条件、キーマップ、オプション | `lua/plugins/*.lua` の各 spec（`config` / `opts` / `keys`） |
| 言語サーバーを filetype ごとに有効にする処理、LspAttach の処理 | `lua/config/lsp.lua` |
| 保存時に整形するかの判定、Biome と Prettier の選択 | `lua/config/format.lua` |
| 常駐する csharpier とのやり取り | `lua/config/csharpier.lua` |
| パーサーの一覧と導入、クエリのコンパイル | `lua/config/treesitter.lua` |
| 補完の先頭の候補を選んでおくか、`<CR>` で確定するかの判定 | `lua/config/completion.lua` |
| `<leader>c` から呼ぶコード操作 | `lua/config/code.lua` |
| 未解決の名前に import を加える処理 | `lua/config/imports.lua` |
| jev-lint での判定 | `lua/config/jev.lua`、ルールと閾値は `jev/` |
| 括弧と `<>` を閉じる規則、`;` を入れる位置の判定、コメントの末尾の Enter | `lua/config/pairs.lua` |
| 括弧と `;`、ひな形の性質と例（テストと `<leader>?` が共に読む） | `lua/config/examples/{pairs,postfix}.lua` |
| `<leader>?` が出す、今のバッファの使い方 | `lua/config/help.lua` |
| 式の後ろに打つひな形（`x.if` など）の判定と展開 | `lua/config/postfix.lua` |
| 書きかけの行を構文解析する共通の関数 | `lua/config/syntax.lua` |
| C と C++ の字下げ | `lua/config/indent.lua`、幅などの設定は `lua/plugins/lang/cpp.lua` の `cinoptions` |
| 入力中の整形、C# の `///` の展開 | `lua/config/typing.lua` |
| フローティングウィンドウの配色 | `lua/config/highlights.lua` |

### 言語を追加する手順

1. `lua/plugins/lang/<言語>.lua` を作り、`Lang` 型の表を返す。項目は `lua/config/lang.lua` の型注釈にある
2. `lua/config/lang.lua` の `M.names` に名前を加える
3. パーサーが要るなら `lua/config/treesitter.lua` の一覧に加える
4. `scripts/nvim-lang-test.lua` の `CASES` に例を加え、`mise run nvim:test:lang` を流す

満たす性質は次のとおり。
`scripts/nvim-lang-test.lua` がすべて検査する。

- 引数なしで起動したとき、言語専用のプラグインと言語サーバーは読み込まれない
- ある言語のファイルを開いたとき、ほかの言語の専用プラグインは読み込まれない
- 実行ファイルが無いマシンでも、警告とエラーは出ない

### ユーティリティモジュール (`lua/utils/`)

| モジュール | 用途 |
|-----------|------|
| `path.lua` | クロスプラットフォームパス操作、ツール検索、Homebrew/Xcodeパス取得 |
| `keymap.lua` | キーマップ設定ヘルパー（`bulk_set`で一括設定可能） |
| `plugin.lua` | `safe_require`でプラグイン読み込み（存在しない場合はnil返却） |
| `autocmd.lua` | 自動コマンド設定 |
| `signs.lua` | 診断・DAPサイン設定 |

### LSP構成

言語サーバーは、その filetype を初めて開いたとき、`vim.lsp.enable` で有効になる。
サーバーの `exe` に書いた実行ファイルが 1 つでも無ければ、有効にしない。
Mason のツールは、各言語の `tools` を集めて mason-tool-installer が入れる。

| 言語 | 言語サーバー | フォーマッタ | 保存時の整形 |
|------|------------|------------|------------|
| TypeScript、JavaScript | tsc（TypeScript 7）、vtsls（プロジェクトが TypeScript 5 以前のとき）、biome | Biome、Prettier | 設定ファイルがあるとき |
| HTML、CSS | html、cssls、tailwindcss（Tailwind を使うプロジェクト） | Biome（CSS、SCSS）、Prettier | 設定ファイルがあるとき |
| JSON | jsonls、upm_lsp（`Packages/manifest.json`） | Biome、Prettier | 設定ファイルがあるとき |
| YAML | yamlls、actionlint（GitHub Actions） | Prettier | 設定ファイルがあるとき |
| TOML | tombi | tombi | 設定ファイルがあるとき |
| XML、UXML | lemminx | lemminx | しない |
| USS | cssls | cssls | しない |
| Markdown | marksman | Prettier | 設定ファイルがあるとき |
| シェル | bashls（shellcheck を呼ぶ） | shfmt | しない |
| Dockerfile | dockerls | dockerls | しない |
| C、C++ | clangd | clangd | `.clang-format` があるとき |
| CMake | neocmake | gersemi | `.gersemirc` があるとき |
| C# | roslyn | csharpier | する |
| Python | basedpyright、ruff | ruff | する |
| Go | gopls | goimports、gofmt | する |
| Rust | rust-analyzer | rustfmt（rust-analyzer 経由） | する |
| Haskell | haskell-language-server | fourmolu | する |
| Swift | sourcekit、swiftlint | swiftformat | する |
| Lua | lua_ls | stylua | する |
| OpenSCAD | openscad_lsp | openscad_lsp | する |
| ShaderLab、HLSL | なし（色付けとバッファ内の単語の補完だけ） | なし | しない |

C、C++、C# は、入力中にも整形する（`lua/config/typing.lua`）。
`scripts/nvim-typing-test.lua` が検査する（`mise run nvim:test:typing`）。

| 言語 | 整形する時 | 条件 |
|------|------------|------|
| C# | `;`、`}`、Enter を打ったとき | なし |
| C、C++ | Enter を打ったとき。直前の文を整形する | `.clang-format` があるとき |

- C と C++ は、本体の `cindent` で字下げする。続きの行と初期化子の並びの幅は、ファイルを開いたときに `.clang-format` の `ContinuationIndentWidth` と `ConstructorInitializerIndentWidth` から読む。無ければ LLVM と同じ 4 にする。ほかの言語は Treesitter で字下げする。書きかけの C++ では構文木が壊れ、Treesitter では引数の行が浅くなるため
- 対象は、各言語の `on_type` に書いた filetype のうち、保存時の整形の条件を満たすファイル
- コメントの中、補完を確定した Enter、マクロの記録中は整形しない
- サーバーの応答より先に次の文字を打つと、その回の整形は行わない
- C# では、宣言の上の行で `///` と打つと、`<summary>` や `<param>` の欄が入る
- C# の字下げは 4 文字。`.editorconfig` に幅があれば、その値を使う（`plugins/lang/cs.lua`）

Mason で入れないものは次のとおり。
- rust-analyzer: rustup のコンポーネント（`rustup component add rust-analyzer rust-src`）。rustaceanvim が起動する
- haskell-language-server: ghcup で GHC、cabal と一緒に入れる（`GHCUP_USE_XDG_DIRS=1`、実行ファイルは `~/.local/bin`）。haskell-tools.nvim が起動する
  - GHC は 9.14.1、HLS は 2.15.0.0。hdb 0.15 の配布物が 9.14.1 でビルドされていて、HLS 2.15 の配布物も 9.14.1 までに対応するため
  - GHC を上げるときは、HLS の配布物の対応（`ghcup list -t ghc` の hls-powered）と、hdb のラッパーの `GHC_VERSION` の両方に合わせる
- fourmolu、shellcheck、actionlint: mise の版を使う。shellcheck と actionlint は、Windows では Mason で入れる
- sourcekit-lsp、clangd（macOS）: Xcode に付属する。clangd は、Windows では Mason で入れる
- openscad-lsp: `cargo install openscad-lsp`

サーバーの注意点は次のとおり。
- clangd の名前は変えない。C++ の一部のプロジェクトを受け持つ別リポジトリのプラグインが、clangd と sourcekit の名前で探して外す
- roslyn は `--daemon-mode` を付けずに起動する。共有サーバーを残すと、Neovim を開き直したときに型を解決できず、補完と型エラーが出ない
- TypeScript のサーバーは、プロジェクトの `node_modules/typescript` の版で選ぶ（`plugins/lang/web.lua` の `installed_ts`）。TypeScript 5 のプロジェクトを tsc で検査すると、プロジェクトの設定では出ないエラーが出る
- basedpyright には、上の階層で最初に見つかった `.venv` の Python を渡す（`plugins/lang/python.lua`）。basedpyright は `.venv` を自分では探さない
- basedpyright の厳しさは `standard`（pyright の既定と同じ）。プロジェクトに `[tool.pyright]` か `[tool.basedpyright]` があると、こちらの設定は使われない。そこに `typeCheckingMode` が無ければ、basedpyright の既定の `recommended` になり警告が増える
- prettierd は使わない。自動で終了せず、ディレクトリごとに 100 MB 前後のプロセスが残る

### 主要キーバインド

キーマップには `desc` を付ける。
`desc` は、[Pages のキーバインド一覧](https://bigdra50.github.io/dotfiles/keybindings/)の説明の列に出る。
`<leader>d` はデバッガーのキーの前半なので、ほかの機能に割り当てない。

| キー | 機能 | 定義場所 |
|------|------|----------|
| `<Space>` | Leader | base.lua |
| `gd`, `<C-]>` | 定義へジャンプ | plugins/lsp.lua |
| `gf` | 参照検索（Lspsaga finder） | plugins/lsp.lua |
| `K` | ホバードキュメント。閉じた折りたたみの上では、折りたたんだ中身 | plugins/lsp.lua |
| `rn` | リネーム（`<leader>cr` と同じ） | plugins/lsp.lua |
| `g[`, `g]` | 前後の診断へ移動 | plugins/lsp.lua |
| `<leader>ff` / `<leader>fg` / `<leader>fb` / `<leader>fh` | ファイル / grep / バッファ / ヘルプの検索（Snacks.picker） | plugins/ui.lua |
| `<leader>fk` | キーマップの検索（Snacks.picker） | plugins/ui.lua |
| `<leader>?` | 今のバッファの使い方を小窓に出す。もう一度押すか `q` で閉じる | plugins/ui.lua |
| `<leader><leader>` | 開いているファイル、最近のファイル、作業フォルダー、編集中のファイルのプロジェクトをまとめて検索 | plugins/ui.lua |
| `<C-\>` | ターミナルの開閉（Snacks.terminal、ノーマルとターミナルモード） | plugins/ui.lua |
| `<leader>i` | inlay hints切り替え | config/lsp.lua |
| `<leader>fmt` | 整形。設定ファイルが無い場所でも動き、結果を通知する | plugins/lsp.lua |
| `-` | 親ディレクトリ（Oil） | plugins/ui.lua |
| `<leader>fe` | ファイルエクスプローラーの開閉（Snacks.explorer、サイドバー） | plugins/ui.lua |
| `<leader>fr` | 編集中のファイルの場所をサイドバーで表示 | plugins/ui.lua |
| `<leader>gd` / `<leader>gb` / `<leader>l` | Git diff / Git blame / Git log（fugitive） | plugins/editor.lua |
| `]h` / `[h` | 次 / 前の git の変更へ移動（gitsigns） | plugins/editor.lua |
| `<leader>gr` / `<leader>gp` / `<leader>gh` | カーソル下の git の変更を取り消す / 表示 / 変更行の強調を切り替え（gitsigns） | plugins/editor.lua |
| `<C-e>` | ウィンドウのサイズ変更（winresizer） | plugins/editor.lua |
| `gt` / `gT`、`<C-k>` / `<C-j>` | 次 / 前の wintab | plugins/ui.lua |
| `<leader>q` | wintab を閉じる | plugins/ui.lua |
| `ss` / `sv` | ウィンドウを上下 / 左右に分割 | base.lua |
| `sh` / `sj` / `sk` / `sl` | 今のファイルを左 / 下 / 上 / 右のウィンドウへ移す（無ければ分割） | plugins/ui.lua |
| `F1` | init.luaを開く | base.lua |
| `jj` | Escapeへマップ（挿入モード） | base.lua |
| `<leader>as` | 選択範囲をClaudeへ送信（ビジュアル） | plugins/ai.lua |
| `<leader>ab` | 現在バッファをClaudeへ追加 | plugins/ai.lua |
| `<leader>aa` / `<leader>ad` | Claude diffを承認 / 却下 | plugins/ai.lua |
| `<leader>ai` | Claude接続状態 | plugins/ai.lua |

`<Space>` を押して 0.3 秒（`timeoutlen`）待つと、続きのキーの一覧が出る（key-menu.nvim、plugins/editor.lua）。
一覧の説明は、キーマップの `desc` から作る。
`<BS>` は 1 つ前の一覧へ戻り、`<Esc>` は閉じる。

- グループの名前（`a` の Claude など）は、plugins/editor.lua の表に加える。名前を付けると、そのキーに一覧を出すキーマップが入る
- `<leader>d` には名前を付けない。付けると `<leader>d` だけのキーマップができる
- 1 つの言語だけで使うグループ（Rust の `r` など）には名前を付けない。一覧では `…` だけが出る

`<leader>?` は、押した時点の設定とバッファの状態から使い方を組み立てる（lua/config/help.lua）。
説明の文を手で書く場所は無い。
`scripts/nvim-help-test.lua` が検査する（`mise run nvim:test:help`）。

| 節 | 出どころ |
|------|------|
| 言語サーバー | 起動中のクライアントの名前、コマンド、ルート |
| 整形 | `config.format` の保存時の判定、`Lang` の `formatters`、`config.typing` の入力中の整形のきっかけ |
| 字下げ | `indentexpr`、`cinoptions` の続きの行と初期化子の幅、`shiftwidth` |
| ひな形 | `Lang` の `postfix` の表 |
| 括弧と `;`、ひな形の性質と例 | `lua/config/examples/` の表のうち、今の filetype の例。性質ごとに先頭から 3 件 |
| キー | `desc` を持つキー。Neovim の既定と `<Plug>` は除く。`<leader>` のキーは key-menu のグループごとに並ぶ |

- `lua/config/examples/` の例は、`nvim-pairs-test` と `nvim-postfix-test` がすべて流す。表に例を加えると、テストと `<leader>?` の両方に入る
- 説明に出す文を変えるときは、表の性質の文を直す

コード操作のキー（plugins/lsp.lua）は次のとおり。
上の `]h` などの git のキーと合わせて `scripts/nvim-code-test.lua` が検査する（`mise run nvim:test:code`）。

| キー | 機能 |
|------|------|
| `<leader>ca`、`Alt+Enter` | カーソル位置か選択範囲への操作の一覧。編集を返す操作は差分も出る |
| `<leader>ci` | 未解決の名前すべてに include や import を加える。候補が 2 つ以上なら選ぶ |
| `<leader>co` | import の整理（Python、TypeScript、Go） |
| `<leader>cf` | 自動で直せるものをまとめて修正（Python、TypeScript など、`source.fixAll` を返すサーバーだけ） |
| `<leader>cr` | リネーム |
| `<leader>ch` | ヘッダーとソースの切り替え（clangd のバッファだけ。plugins/lang/cpp.lua） |
| `<leader>cj` | 関数の名前と中身の食い違いを jev-lint で調べ、診断に出して結果を知らせる（C++ だけ）。保存時にも自動で調べる |

- WezTerm は標準で `Alt+Enter` を全画面の切り替えに使うので、`.wezterm.lua` で外してある
- `<leader>ci` は、サーバーが返す操作の題名で import の操作を見分ける。言語サーバーを加えたら、`lua/config/imports.lua` の `TITLES` に題名を加える
- C++ で自作のヘッダーを加えるには、`compile_commands.json` が要る
- clangd を `--header-insertion=never` で起動すると、補完は include を加えない。`<leader>ci` の結果は clangd の版で変わる（18 は加え、Apple の 21 は加えない）
- Python で自作のモジュールを加えるには、`pyproject.toml` などのプロジェクトの目印が要る
- Rust の `<leader>ca` と `Alt+Enter` は、操作をグループにまとめる rustaceanvim の一覧を出す
- jev-lint の判定は、ファイルを GitHub Copilot へ送る。送ってよいかを、最初の保存か `<leader>cj` のときに、リポジトリごとに 1 回だけ尋ねる
  - 答えは `~/.local/state/nvim/jev-repositories.json` に残る。断ったリポジトリでは、保存しても何も起きない。`<leader>cj` を押すとまた尋ねる
  - 許可を取り消すには、このファイルから該当の行を消す
  - ghq で取得して `npm run build` した `bigdra50/jev-lint` と、`copilot login` が要る。npm の `jev-lint` は `copilot:` のモデルに対応していない
  - `.h` は C として扱われるので、対象にならない
  - `scripts/nvim-jev-test.lua` が、通信せずに検査する（`mise run nvim:test:jev`）

折りたたみのキー（plugins/editor.lua の nvim-ufo）は次のとおり。
一覧と合わせて `scripts/nvim-fold-test.lua` が検査する（`mise run nvim:test:fold`）。

| キー | 機能 |
|------|------|
| `za` | カーソル位置の折りたたみを開閉 |
| `zc` / `zo` | 閉じる / 開く |
| `zM` / `zR` | すべて閉じる / すべて開く |
| `zj` / `zk` | 次の折りたたみの先頭 / 前の折りたたみの末尾へ移動 |

補完のキー（挿入モード、plugins/lsp.lua の blink.cmp）は次のとおり。
`scripts/nvim-keys-test.lua` が検査する（`mise run nvim:test:keys`）。
キーと応答が重なる順番は `mise run nvim:verify` が検査する。
守る性質と調べ方は、リポジトリ直下の `.claude/skills/verify-nvim-insert/SKILL.md` にある。

| キー | 機能 |
|------|------|
| `<Tab>` | 選んだ候補（最初は先頭）を確定。打ち終えた単語と同じ名前のスニペットがあれば展開。候補が無ければスニペットの次の欄、または字下げ |
| `<S-Tab>` | スニペットの前の欄、または字下げを 1 段戻す |
| `<C-n>` / `<C-p>` | 次 / 前の候補。候補が出ていなければ出す |
| `<CR>` | 選んだ候補（最初は先頭）を確定。候補の名前を打ち終えていれば改行。import が加わる候補なら確定するが、C と C++ では改行する |
| `<C-e>` | 候補を閉じ、入力した文字へ戻す |
| `<C-u>` / `<C-b>` | 説明を上 / 下へスクロール |

先頭の候補を最初から選んでおくかは `lua/config/completion.lua` が決める。
文章（Markdown、テキスト、コミットメッセージ）とコメントの中では選んでおかないので、`<C-n>` で選ぶまで `<CR>` は改行になる。
まだ閉じていない `/*` の中も、コメントとして扱う。
スニペットの入力中も選んでおかず、`<Tab>` は自分で選んだ候補だけを確定する。
`for` のようなキーワードを打ち終えたとき、`<Tab>` は同じ名前のスニペットを展開し、`<CR>` は改行する。
数字だけを入力したときは、`<C-n>` を押すまで候補を出さない。
バッファの単語のうち、入力した文字で始まらないもの（`Node` と打ったときの `LampNode`）は、先頭にあっても `<CR>` では確定しない。
確定するのは、`<Tab>` か、`<C-n>` で選んだ後の `<CR>` になる。
import が加わる候補かは、候補に付く編集で見分ける。
編集を後から返すサーバー（rust-analyzer、roslyn、tsc、vtsls）は、`completion.lua` の `LAZY_IMPORT` にある目印で見分ける。

式の後ろに `.` と名前を打つと、ひな形に展開できる（挿入モード、lua/config/postfix.lua）。
`scripts/nvim-postfix-test.lua` が検査する（`mise run nvim:test:postfix`）。

| 打つ文字 | 展開した結果 | 言語 |
|------|------|------|
| `a > 0.if` | `if (a > 0) { }` | C、C++、C# |
| `names().foreach` | C++ は `for (auto &&item : names()) { }`、C# は `foreach (var item in names()) { }` | C++、C# |
| `now().var` | `auto value = now();`、`var value = now();` | C++、C# |
| `x.static_cast` | `static_cast<T>(x)` | C++ |
| `MoveNode.make_shared` | `std::make_shared<MoveNode>()` | C++ |

- ひな形の一覧は `lua/plugins/lang/{cpp,cs}.lua` にある。Go では gopls が同じ働きの候補を返す
- メンバーの名前が先に並ぶ。ひな形の名前を打ち終えると、ひな形がメンバーの途中までの一致より先になる
- 文になるひな形（`if`、`var` など）は、その行が式だけの文のときに出る。引数、代入の右辺、`return` の後では出ない
- 数値の直後では、2 文字打つと出る。`0.f` の後の Enter を、ひな形の確定にしないため
- 言語を加えるには、`Lang` の `postfix` に、メンバーの参照を表すノードの種類とひな形の表を書き、`lua/config/examples/postfix.lua` に例を加える

括弧と `;` の自動入力（挿入モード、lua/config/pairs.lua）は次のとおり。
`scripts/nvim-pairs-test.lua` が検査する（`mise run nvim:test:pairs`）。

| 打つ文字 | 動き | 対象 |
|------|------|------|
| `;` | 文の終わりの閉じ括弧を越えた先に入る。`v{foo(1\|)}` は `v{foo(1)};` になる | C、C++、C#、Rust、JavaScript、TypeScript |
| `<` | 型引数なら `>` を補う。`>` を打つと越える | C、C++、C#、Rust、Swift、TypeScript |
| `{` | class、struct、enum、union なら `};` を補う | C、C++ |
| `<C-v>;` | `;` をその場に入れる | すべて |
| Enter | 行コメントの末尾では、次の行に `//` や `--` を入れない。コメントの途中と、`///` などの文書コメントでは入れる | パーサーのある言語 |
| `(` の後の Enter | `)` をカーソルの右に残す。ほかの言語では、`)` は独立した行になる | C、C++ |
| 補完の確定 | 値を返さない関数の呼び出しが文になる場所なら、末尾に `;` も入る。`sto` から `stop();` になる | C++ |

- 文字列、コメント、`for` の `( )`、文が並ぶ `{ }` の中では、`;` はその場か、ブロックの内側に入る
- Rust の `vec![item]` では、`;` はその場に入る。`[0; 3]` と区別できないため
- `typescriptreact` では `<` を閉じない。タグを閉じる nvim-ts-autotag と `>` の割り当てが重なるため
- 同じ理由で、Rust と TypeScript では nvim-ts-autotag のタグ閉じを切ってある。`html!` などのマクロの中でも、閉じタグは自動で入らない
- パーサーが無い言語では、`;` は `)` と `]` だけを越える
- `<` に続けて空白、`=`、`<` を打つと、補った `>` は消える
- 補完の確定で `;` が入るのは、clangd が戻り値の型を `void` と返した関数だけ。多重定義のある関数（`push_back` など）では、確定の後に引数ヒントを求め、どの定義も値を返さなければ `;` を加える
- 引数、代入の右辺、`return`、宣言、class の本体では入らない
- 確定で入った `;` の直後に自分で `;` を打っても、重ならない。2 つ目からと、挿入モードを抜けた後は、そのまま入る
- マクロの記録中は、どれも動かない

デバッグ関連（nvim-dap + xcodebuild.nvim）のキーバインドは次のとおり。

| キー | 機能 |
|------|------|
| `<leader>dd` | ビルド＆デバッグ |
| `<leader>dc` | 続行 |
| `<leader>ds` | ステップオーバー |
| `<leader>di` | ステップイン |
| `<leader>do` | ステップアウト |
| `<leader>b` | ブレークポイント切り替え。nvim-dap を読み込む前でも動く |
| `<leader>B` | メッセージ付きのブレークポイント（ログポイント） |
| `F5` | 続行（Rust バッファでセッションが無いときは debuggables を選ぶ） |
| `F9` | ブレークポイント切り替え |
| `F10` / `F11` / `F12` | ステップオーバー / ステップイン / ステップアウト |

Rust バッファのキーバインド（plugins/lang/rust.lua、バッファローカル）は次のとおり。

| キー | 機能 |
|------|------|
| `<leader>ca`、`Alt+Enter` | code action（グループ表示） |
| `<leader>re` | カーソル行のエラーコードの解説（`rustc --explain`） |
| `<leader>rf` | カーソル行の診断の全文（cargo の出力と同じ形） |
| `<leader>rr` / `<leader>rR` | カーソル下のターゲットを実行 / 一覧から選んで実行 |
| `<leader>rd` / `<leader>rD` | カーソル下のターゲットをデバッグ / 一覧から選んでデバッグ |
| `<leader>rt` | テストを選んで実行（neotest に結果を出す） |
| `<leader>rm` | マクロを展開 |
| `<leader>rc` / `<leader>rp` / `<leader>ro` | Cargo.toml / 親モジュール / docs.rs を開く |

テスト（neotest）のキーバインドは次のとおり。

| キー | 機能 |
|------|------|
| `<leader>tn` / `<leader>tf` / `<leader>ta` | カーソル下 / ファイル / 全部のテストを実行 |
| `<leader>tl` / `<leader>td` / `<leader>tS` | 前回のテストを再実行 / カーソル下をデバッグ / 停止 |
| `<leader>ts` / `<leader>to` / `<leader>tO` | サマリー / 出力 / 出力パネル |

### 特記事項

- 非推奨APIの警告は抑制していない。出どころは `:checkhealth vim.deprecated` で確かめる
- Masonツールは、未インストールのものだけを起動の3秒後に入れる（`auto_update = false`）。確認は24時間に1回で、ツールの一覧が変わったときはすぐに行う（`plugins/lsp.lua` の `tools_check_due`）
- Node.js と Perl の provider は無効（`base.lua`）。lazy.nvim の luarocks 連携も無効
- 0.14 nightly で全プラグインを読み込み、引数なしの `:checkhealth` を headless で流すと、`vim.deprecated` の後で止まった。名前を指定すれば最後まで流れる
- Python環境: `~/.venvs/nvim/bin/python`を優先、なければuvプロジェクト
- Markdown のプレビューは 2 つある
  - `:Vivify`: mise で入れた `viv` を使う。`viv` が無いマシンと Windows では、コマンドが無い
  - `:MarkdownPreview`: Windows でも使える
- `viv` のサーバーは、そのままでは LAN の機器からもファイルを読める。mise の `postinstall` と `.config/vivify/loopback.cjs` で localhost だけに限定しているので、Homebrew の版は使わない
- Snacks.nvim: dashboard、picker、terminal、input、notifier、image preview（wezterm）等を統合。ファジーファインダーとターミナルは Snacks だけを使う
- picker の files と grep は Unity の `*.meta` を除く。入力欄の `<C-u>` / `<C-d>` は挿入モードの既定の動きのまま
- Snacks の input、picker（`vim.ui.select`）、dashboard は UIEnter で有効になる。headless の `:checkhealth snacks` ではエラーになるが、異常ではない
- nvim-treesitter は main ブランチ。パーサーは `tree-sitter` CLI（mise で入れる）でビルドし、`stdpath("data")/site` に入る。highlight と indent（C と C++ を除く）は `plugins/editor.lua` の FileType の autocmd で有効にする。クエリのコンパイルは画面を止めるので、`config/treesitter.lua` が 1 種類ずつ間を空けて行う。一覧に無い言語のパーサーは、その言語のファイルを開いたときに入る
- inlay hints は最初の LspAttach で有効になる。`<leader>i` で消すと、次のファイルを開いても消えたまま
- Haskell の hoogle 検索（`<leader>hs`）は telescope が無いのでブラウザーで開く。ローカルの hoogle と fast-tags は入れていない
- Haskell のデバッグは hdb（mise の `github:well-typed/haskell-debugger`、ラッパーを PATH に出す）と nvim-dap で行う
  - haskell-tools が起動設定を見つけるのは、`cabal.project`（`packages:` の下に字下げしたパスを並べる形）か `stack.yaml` のあるプロジェクトだけ。どれにも当たらないときは `hdb: このファイルの main` の起動設定を使う（`plugins/lang/haskell.lua`）
  - hdb 0.15 は runInTerminal で実体の `bin/hdb` を起動させ、dylib を読めずに終了する。`plugins/lang/haskell.lua` で、PATH 上の `hdb`（ラッパー）に差し替えている
- Rustファイルはinlay hintsとcode lensがデフォルト有効。暗黙のdrop、束縛モード、クロージャのキャプチャ、省略されたライフタイムも表示する
- Rustのdap構成は自動で読み込まない（rustaceanvimの`dap.autoload_configurations = false`）。自動の読み込みは起動のたびに全ターゲットを`cargo build`する。その間に保存すると、clippyの診断を受け取れない場合がある
- DAPのサインには通常のUnicode記号を使う。Neovim 0.12では表示内容の無いサインは記録されず、ブレークポイントも登録されない
- 外部プロセス（Claude Code等）のファイル変更は、0.13 以降は本体の `autoread` の監視で自動反映する。0.12 以前では、1秒間隔のタイマーとフォーカス系イベントの`checktime`を使う（`utils/autocmd.lua`の`setup_external_file_reload`）
- フローティングウィンドウは、枠と中身を同じ不透明な背景にそろえる（`config/highlights.lua`）。編集画面の背景は WezTerm に合わせて透過なので、窓を出すプラグインを加えたら、そのグループを `LINKS` に加える
- 使っていない変数や import のヒントは、文字の色だけで示し、行の下には出さない（`utils/signs.lua` の `virtual_lines`）。全文は `gl` で出る
- 折りたたみの範囲は Treesitter から得る。C# だけは、`#region` の範囲を返す roslyn を先に使い、roslyn が応えない間は Treesitter を使う
- 行番号は絶対の番号だけを出す。`relativenumber` を持つ古いセッションは、開いたときに外す（`base.lua` の `SessionRelativeNumber`）
- 折りたたみは `foldlevel` を 99 のまま使う。`foldlevel=0` を持つ古いセッションは、開いたときに 99 へ直す（`plugins/editor.lua` の `SessionFoldLevel`）
- 補完は blink.cmp v1。LSP、スニペット、バッファ内の単語、パスの候補を出す
- `config/warmup.lua` は、最後の打鍵から 200 ms 空くたびに、共通のプラグインと、作業フォルダーで最近開いた 2 言語のクエリを先に読み込む
- claudecode.nvimは`terminal.provider = "none"`。Claude CLIはWezTermの別ペインで起動し、`~/.claude/ide/<port>.lock`経由でWebSocket自動接続される
