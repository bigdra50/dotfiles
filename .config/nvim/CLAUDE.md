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
  ├── lua/base.lua (基本設定、キーマップ、Leader=Space)
  └── lua/config/lazy.lua
        ├── lua/config/treesitter.lua (パーサーの一覧と install の task)
        └── lua/plugins/*.lua (プラグイン定義)
              ├── ui.lua      - カラースキーム、Snacks.nvim（picker、terminal を含む）、Oil、ステータスライン
              ├── lsp.lua     - Mason、LSP、Formatter、Linter、補完
              ├── editor.lua  - Treesitter、Git統合、デバッグ
              ├── ai.lua      - Claude Code IDE統合（claudecode.nvim、外部ターミナル運用）
              ├── go.lua      - Go固有設定
              ├── haskell.lua - Haskell固有設定（haskell-tools.nvim）
              └── rust.lua    - Rust固有設定（rustaceanvim、crates.nvim、neotest）
```

### プラグイン設定の置き場所

プラグインの定義、遅延読み込みの条件、キーマップとオプションは、すべて `lua/plugins/*.lua` の各 spec（`config` / `opts` / `keys`）に書く。

### ユーティリティモジュール (`lua/utils/`)

| モジュール | 用途 |
|-----------|------|
| `path.lua` | クロスプラットフォームパス操作、ツール検索、Homebrew/Xcodeパス取得 |
| `keymap.lua` | キーマップ設定ヘルパー（`bulk_set`で一括設定可能） |
| `plugin.lua` | `safe_require`でプラグイン読み込み（存在しない場合はnil返却） |
| `autocmd.lua` | 自動コマンド設定 |
| `signs.lua` | 診断・DAPサイン設定 |

### LSP構成

Mason経由で自動インストールするツールは次のとおり（`mason-tool-installer`で管理）。
- `gopls`, `pyright`, `ruff`, `bash-language-server`, `netcoredbg`, `codelldb`, `roslyn`（Crashdummyy のレジストリ）
- rust-analyzer: rustup のコンポーネント（`rustup component add rust-analyzer rust-src`）。Mason では入れず、rustaceanvim が起動する
- Roslyn LSP（C#/Razor）: seblyng/roslyn.nvim
- haskell-language-server: ghcup で GHC、cabal と一緒に入れる（`GHCUP_USE_XDG_DIRS=1`、実行ファイルは `~/.local/bin`）。haskell-tools.nvim が起動する
  - GHC は 9.14.1、HLS は 2.15.0.0。hdb 0.15 の配布物が 9.14.1 でビルドされていて、HLS 2.15 の配布物も 9.14.1 までに対応するため
  - GHC を上げるときは、HLS の配布物の対応（`ghcup list -t ghc` の hls-powered）と、hdb のラッパーの `GHC_VERSION` の両方に合わせる
- sourcekit-lsp: Swift用（visionOSシミュレータ対応コメントアウト有）
- UPM LSP: Unityパッケージマニフェスト用カスタムLSP

フォーマッタはconform.nvimで設定し、保存時に自動実行する。
- Go: goimports → gofmt
- Python: ruff_format → ruff_organize_imports
- C#: csharpier（`~/.dotnet/tools/csharpier`）
- Swift: swiftformat
- Rust: rust-analyzer 経由の rustfmt（conform の LSP フォールバック）
- Haskell: fourmolu（mise の `github:fourmolu/fourmolu`）。HLS の formattingProvider も fourmolu

### 主要キーバインド

キーマップには `desc` を付ける。
`desc` は、[Pages のキーバインド一覧](https://bigdra50.github.io/dotfiles/keybindings/)の説明の列に出る。
`<leader>d` はデバッガーのキーの前半なので、ほかの機能に割り当てない。

| キー | 機能 | 定義場所 |
|------|------|----------|
| `<Space>` | Leader | base.lua |
| `gd`, `<C-]>` | 定義へジャンプ | plugins/lsp.lua |
| `gf` | 参照検索（Lspsaga finder） | plugins/lsp.lua |
| `K` | ホバードキュメント | plugins/lsp.lua |
| `rn` | リネーム | plugins/lsp.lua |
| `g[`, `g]` | 前後の診断へ移動 | plugins/lsp.lua |
| `<leader>ff` / `<leader>fg` / `<leader>fb` / `<leader>fh` | ファイル / grep / バッファ / ヘルプの検索（Snacks.picker） | plugins/ui.lua |
| `<leader><leader>` | 開いているファイル、最近のファイル、作業フォルダー、編集中のファイルのプロジェクトをまとめて検索 | plugins/ui.lua |
| `<C-\>` | ターミナルの開閉（Snacks.terminal、ノーマルとターミナルモード） | plugins/ui.lua |
| `<leader>i` | inlay hints切り替え | plugins/lsp.lua |
| `-` | 親ディレクトリ（Oil） | plugins/ui.lua |
| `<leader>fe` | ファイルエクスプローラーの開閉（Snacks.explorer、サイドバー） | plugins/ui.lua |
| `<leader>fr` | 編集中のファイルの場所をサイドバーで表示 | plugins/ui.lua |
| `<leader>gd` / `<leader>l` | Git diff / Git log（fugitive） | plugins/editor.lua |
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

デバッグ関連（nvim-dap + xcodebuild.nvim）のキーバインドは次のとおり。

| キー | 機能 |
|------|------|
| `<leader>dd` | ビルド＆デバッグ |
| `<leader>dc` | 続行 |
| `<leader>ds` | ステップオーバー |
| `<leader>di` | ステップイン |
| `<leader>do` | ステップアウト |
| `<leader>b` | ブレークポイント切り替え |
| `F5` | 続行（Rust バッファでセッションが無いときは debuggables を選ぶ） |
| `F9` | ブレークポイント切り替え |
| `F10` / `F11` / `F12` | ステップオーバー / ステップイン / ステップアウト |

Rust バッファのキーバインド（rust.lua、バッファローカル）は次のとおり。

| キー | 機能 |
|------|------|
| `<leader>ca` | code action（グループ表示） |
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
- Masonツールは起動時に未インストールのものだけを入れる（`auto_update = false`、確認は24時間に1回）
- Node.js と Perl の provider は無効（`base.lua`）。lazy.nvim の luarocks 連携も無効
- 0.14 nightly で全プラグインを読み込み、引数なしの `:checkhealth` を headless で流すと、`vim.deprecated` の後で止まった。名前を指定すれば最後まで流れる
- Python環境: `~/.venvs/nvim/bin/python`を優先、なければuvプロジェクト
- Snacks.nvim: dashboard、picker、terminal、input、notifier、image preview（wezterm）等を統合。ファジーファインダーとターミナルは Snacks だけを使う
- picker の files と grep は Unity の `*.meta` を除く。入力欄の `<C-u>` / `<C-d>` は挿入モードの既定の動きのまま
- Snacks の input、picker（`vim.ui.select`）、dashboard は UIEnter で有効になる。headless の `:checkhealth snacks` ではエラーになるが、異常ではない
- nvim-treesitter は main ブランチ。パーサーは `tree-sitter` CLI（mise で入れる）でビルドし、`stdpath("data")/site` に入る。highlight と indent は `plugins/editor.lua` の FileType の autocmd で有効にする。一覧に無い言語のパーサーは、その言語のファイルを開いたときに入る
- Goファイルはinlay hintsがデフォルト有効
- Haskell の hoogle 検索（`<leader>hs`）は telescope が無いのでブラウザーで開く。ローカルの hoogle と fast-tags は入れていない
- Haskell のデバッグは hdb（mise の `github:well-typed/haskell-debugger`、ラッパーを PATH に出す）と nvim-dap で行う
  - haskell-tools が起動設定を見つけるのは、`cabal.project`（`packages:` の下に字下げしたパスを並べる形）か `stack.yaml` のあるプロジェクトだけ。どれにも当たらないときは `hdb: このファイルの main` の起動設定を使う（`plugins/haskell.lua`）
  - hdb 0.15 は runInTerminal で実体の `bin/hdb` を起動させ、dylib を読めずに終了する。`plugins/haskell.lua` で、PATH 上の `hdb`（ラッパー）に差し替えている
- Rustファイルはinlay hintsとcode lensがデフォルト有効。暗黙のdrop、束縛モード、クロージャのキャプチャ、省略されたライフタイムも表示する
- Rustのdap構成は自動で読み込まない（rustaceanvimの`dap.autoload_configurations = false`）。自動の読み込みは起動のたびに全ターゲットを`cargo build`する。その間に保存すると、clippyの診断を受け取れない場合がある
- DAPのサインには通常のUnicode記号を使う。Neovim 0.12では表示内容の無いサインは記録されず、ブレークポイントも登録されない
- 外部プロセス（Claude Code等）のファイル変更は1秒間隔のタイマー + フォーカス系イベントの`checktime`で自動反映（`utils/autocmd.lua`の`setup_external_file_reload`。非アクティブなペイン/タブでも反映される）
- claudecode.nvimは`terminal.provider = "none"`。Claude CLIはWezTermの別ペインで起動し、`~/.claude/ide/<port>.lock`経由でWebSocket自動接続される
