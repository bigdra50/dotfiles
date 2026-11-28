# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

Neovim設定ファイル。
lazy.nvimによるプラグイン管理、LSP/補完/デバッグ機能を備えた開発環境。

## Commands

```bash
# ヘルスチェック
nvim --headless "+checkhealth" +q

# プラグイン更新
nvim --headless "+Lazy sync" +q

# LSPツールのインストール
nvim --headless "+MasonUpdate" +q

# 設定の文法チェック
nvim --headless -u init.lua +q
```

## Architecture

### 起動フロー

```
init.lua
  ├── ~/.vimrc (互換性のため読み込み、termencodingは除外)
  ├── lua/base.lua (基本設定、キーマップ、Leader=Space)
  └── lua/config/lazy.lua
        └── lua/plugins/*.lua (プラグイン定義)
              ├── ui.lua      - カラースキーム、Snacks.nvim、Oil、ステータスライン
              ├── lsp.lua     - Mason、LSP、Formatter、Linter、補完
              ├── editor.lua  - Treesitter、Telescope、Git統合、デバッグ
              ├── ai.lua      - Claude Code IDE統合（claudecode.nvim、外部ターミナル運用）
              ├── go.lua      - Go固有設定
              └── rust.lua    - Rust固有設定（rustaceanvim、crates.nvim、neotest）
```

### プラグイン設定の二層構造

- `lua/plugins/*.lua`: lazy.nvimプラグイン定義（依存関係、遅延読み込み条件）
- `after/plugin/*.rc.lua`: プラグイン読み込み後の詳細設定（キーマップ、オプション）
- `plugin/*.lua`: 起動時に読み込む設定（lspconfig, lspsaga）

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
- `gopls`, `pyright`, `bash-language-server`, `netcoredbg`, `codelldb`
- rust-analyzer: rustup のコンポーネント（`rustup component add rust-analyzer rust-src`）。Mason では入れず、rustaceanvim が起動する
- Roslyn LSP（C#/Razor）: seblyng/roslyn.nvim
- sourcekit-lsp: Swift用（visionOSシミュレータ対応コメントアウト有）
- UPM LSP: Unityパッケージマニフェスト用カスタムLSP

フォーマッタはconform.nvimで設定し、保存時に自動実行する。
- Go: goimports → gofmt
- Python: ruff_format → ruff_organize_imports
- C#: csharpier（`~/.dotnet/tools/csharpier`）
- Swift: swiftformat
- Rust: rust-analyzer 経由の rustfmt（conform の LSP フォールバック）

### 主要キーバインド

| キー | 機能 | 定義場所 |
|------|------|----------|
| `<Space>` | Leader | base.lua |
| `gd`, `<C-]>` | 定義へジャンプ | lspsaga.rc.lua |
| `gf` | 参照検索（Lspsaga finder） | lspsaga.rc.lua |
| `K` | ホバードキュメント | lspsaga.rc.lua |
| `rn` | リネーム | lspsaga.rc.lua |
| `g[`, `g]` | 前後の診断へ移動 | lspsaga.rc.lua |
| `<leader>ff` | ファイル検索 | telescope.rc.lua |
| `<leader>fg` | grep検索 | telescope.rc.lua |
| `<leader>i` | inlay hints切り替え | lspconfig.lua |
| `-` | 親ディレクトリ（Oil） | ui.lua |
| `F1` | init.luaを開く | base.lua |
| `jj` | Escapeへマップ（挿入モード） | base.lua |
| `<leader>as` | 選択範囲をClaudeへ送信（ビジュアル） | ai.lua |
| `<leader>ab` | 現在バッファをClaudeへ追加 | ai.lua |
| `<leader>aa` / `<leader>ad` | Claude diffを承認 / 却下 | ai.lua |
| `<leader>ai` | Claude接続状態 | ai.lua |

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

- Neovim 0.12+の非推奨API警告は`vim.deprecate`で抑制中
- `vim.tbl_flatten`警告も`vim.notify`で抑制中
- Masonツールは24時間間隔で自動更新
- Python環境: `~/.venvs/nvim/bin/python`を優先、なければuvプロジェクト
- Snacks.nvim: dashboard、picker、notifier、image preview（wezterm）等を統合
- Goファイルはinlay hintsがデフォルト有効
- Rustファイルはinlay hintsとcode lensがデフォルト有効。暗黙のdrop、束縛モード、クロージャのキャプチャ、省略されたライフタイムも表示する
- Rustのdap構成は自動で読み込まない（rustaceanvimの`dap.autoload_configurations = false`）。自動の読み込みは起動のたびに全ターゲットを`cargo build`する。その間に保存すると、clippyの診断を受け取れない場合がある
- DAPのサインには通常のUnicode記号を使う。Neovim 0.12では表示内容の無いサインは記録されず、ブレークポイントも登録されない
- 外部プロセス（Claude Code等）のファイル変更は1秒間隔のタイマー + フォーカス系イベントの`checktime`で自動反映（`utils/autocmd.lua`の`setup_external_file_reload`。非アクティブなペイン/タブでも反映される）
- claudecode.nvimは`terminal.provider = "none"`。Claude CLIはWezTermの別ペインで起動し、`~/.claude/ide/<port>.lock`経由でWebSocket自動接続される
