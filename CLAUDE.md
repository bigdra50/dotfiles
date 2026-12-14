# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

個人用dotfilesリポジトリ。
シンボリックリンクベースで設定ファイルを管理。

- リポジトリ: `~/dev/github.com/bigdra50/dotfiles`
- 対応OS: macOS, Linux, WSL
- Windows は [dotfiles-win](https://github.com/bigdra50/dotfiles-win) で管理

## Key Commands

```bash
# フルセットアップ（mise task経由）
mise run setup                      # 全ステップ実行
mise run setup:symlinks             # シンボリンクのみ
mise run setup:claude               # Claude設定のみ
./install.sh                        # シム（mise run setup へ委譲）
./install.sh --only symlinks,claude # 特定ステップのみ

# 新規マシンセットアップ（ワンライナー）
curl -fsSL https://raw.githubusercontent.com/bigdra50/dotfiles/master/bootstrap | bash

# Markdown 文体検査（textlint + 一文一行）
mise run md:lint                    # 追跡している *.md 全件
bash scripts/md-lint.sh <file.md>   # 指定ファイルだけ
```

## Architecture

### Zsh設定 (`.config/zsh/` = `$ZDOTDIR`)

ロード順序:
1. `~/.zshenv` - ZDOTDIR設定のみ → `$ZDOTDIR/.zshenv` に委譲
2. `$ZDOTDIR/.zshenv` (全 zsh) - XDG設定、FPATH → `env.zsh` + `func-core.zsh` → `$ZDOTDIR/.zshenv_local` → `~/.zshenv_local`
   - `env.zsh` - 正準PATH順序 (mise shims 静的prepend)、GOPATH 等の常時 export
   - `func-core.zsh` - 非対話でも必要な関数 (gh のアカウント自動選択)
3. `$ZDOTDIR/.zprofile` (login) - path_helper が PATH を再構成した後に `env.zsh` を再 source
4. `$ZDOTDIR/.zshrc` (対話のみ) - 以下を順にロード:
   - `interface.zsh` - compinit、atuin、Starship、viバインディング
   - `extensions.zsh` - プラグインロード
   - `.zshrc_local` - ローカルオーバーライド

非対話シェル (スクリプト、Claude Code のツールシェル等) は 1-3 のみ通るため、
PATH・環境変数・常時関数は `.zshrc` チェーンではなく `env.zsh` / `func-core.zsh` に置く。

### ツール管理・セットアップ

| ファイル | 用途 |
|---------|------|
| `mise.toml` | セットアップタスク定義（`setup:*`） |
| `.config/mise/config.toml` | グローバルツール定義（ランタイム + CLI） |
| `tools.toml` | プラットフォーム固有ツール（brew/apt） |
| `scripts/setup/*.sh` | 各タスクのbash実装 |

miseがオーケストレーター。

mise 活用パターン:
- `MISE_ENV=staging mise run deploy`: 環境プロファイル切り替え（`.mise.staging.toml`）
- `mise lock`: ツールバージョンをチェックサム付きでロック
- `mise prepare`: lockfile変更を検知して依存インストールを自動実行
- hk（git hookマネージャ）: `.hk.toml` or `.mise.toml` 内でフック定義

### シンボリンク対象

| ソース | リンク先 |
|--------|----------|
| `.*` (ルート) | `~/.*` |
| `.config/*` | `~/.config/*` |
| `.claude/` | `~/.claude/` |
| `.ssh/config` | `~/.ssh/config` (config のみ。鍵は管理しない) |

Zsh設定は `.config/zsh/` に統合。
`ZDOTDIR=$XDG_CONFIG_HOME/zsh` で参照。

プラットフォーム固有の除外:
- Linux/WSL: `.yabairc`, `.skhdrc`（macOS専用）

`.config/cursor` はリンクしない。
Cursor が `cli-config.json` へ認証情報を書き込み、同じディレクトリに会話履歴も置くためである。
代わりに `apply_cursor_config`（`scripts/setup/symlinks.sh`）が、`attribution` だけを live の `cli-config.json` へ合成する。
ほかのキーはマシンごとに違うので、各マシンの値を残す。

### ローカルオーバーライド

マシン固有の設定は次のファイルに記述する（git 追跡外）。
- `$ZDOTDIR/.zshrc_local` (`~/.config/zsh/.zshrc_local`)
- `$ZDOTDIR/.zshenv_local` (`~/.config/zsh/.zshenv_local`): repo の作業ツリー内にあり、`.gitignore` の `*_local` だけで追跡外になっている
- `~/.zshenv_local`: 秘密情報はここに限る。`$ZDOTDIR/.zshenv_local` の後に読むので、同じ変数はこちらが勝つ
- `~/.ssh/config.d/local.conf`: マシン固有 ssh ホスト
- `~/.claude/local-instructions.md`（Claude のマシンローカルメモリ。`.claude/CLAUDE.md` から import され、無いマシンでは無視。repo 外に平置きのため gitignore 不要）

プロファイル固有の設定（`~/.gitconfig_local`、`~/.gitconfig-<profile>`、`~/.ssh/config.d/<profile>.conf`）は
この repo では管理せず、別の private な dotfiles の setup.sh が配備する。
この repo は汎用フック（`[include]`、`Include config.d/*.conf`、`GH_ORG_CONFIG` 参照）だけを持ち、
固有識別子の混入は `.gitleaks.toml` の custom rules が commit 時に遮断する。


## Claude Code設定 (`.claude/`)

```
.claude/
├── agents/         # サブエージェント定義
├── commands/       # カスタムスラッシュコマンド
├── hooks/          # フックスクリプト
├── output-styles/  # 出力スタイル
├── rules/          # コーディングルール（言語別）
├── scripts/        # hooks/skills が参照する補助スクリプト（セッションID解決等）
├── tools/          # 補助スクリプト（statusline 用）
├── .textlintrc.json        # Markdown 文体検査の設定（正本）
├── .textlintrc.hook.json   # md を書いた直後の hook が読む、規則を絞った設定
├── .textlintignore         # エージェント向けプロンプトの除外
├── prh-writing-style.yml   # writing-style.md を機械検査へ移した辞書
├── package.json            # textlint の依存（lockfile も追跡）
├── settings.json
└── statusline.sh
```

セットアップは `mise run setup:claude`（`scripts/setup/claude.sh`）で実行。

skills は [bigdra50/skills](https://github.com/bigdra50/skills) と [bigdra50/unity-cli](https://github.com/bigdra50/unity-cli) で管理し、このリポジトリには置かない。
例外は、このリポジトリのコードを検査するスキル（`.claude/skills/verify-*`）で、対象のコードと同じ変更で直す。
導入は apm（[Microsoft Agent Package Manager](https://github.com/microsoft/apm)）で行う。
宣言的マニフェスト `.apm/apm.yml` に各スキルを `<owner/repo>/<skill-dir>` のサブパスで列挙する。
リポジトリ直下は apm パッケージではないため、個別のスキルフォルダを指す。
`scripts/setup/claude.sh` が apm を `~/.local`（sudo 不要）へ導入し、`apm install -g` でユーザスコープ `~/.claude/skills` へ展開する。
スキルの追加・削除は `.apm/apm.yml` を編集して `mise run setup:claude` で反映し、最新追従は `apm update -g`。
旧 `npx skills`（skillpm）状態が残っている場合はセットアップ時に自動でバックアップ退避して apm へ移行する。

settings.json だけは symlink にせず、`apply_claude_settings` が jq で live 側へマージして適用する。
Claude Code が実行時に atomic write で保存するため symlink は保存のたびに実ファイル化して乖離する。
dotfiles 版が定義するキーは dotfiles が勝ち、live 側だけにあるランタイムキーは保持される。
設定を恒久変更するときは dotfiles 側を編集して `mise run setup:claude` で適用する。

### Markdown 文体検査

`.claude/rules/writing-style.md` の規範のうち静的に検査できる部分を textlint に移してある。
詳細と全体図は [architecture.md](docs/architecture.md) の「Markdown 文体検査」を参照。

`scripts/md-lint.sh` が唯一の実行経路で、`mise run md:lint`・CI・2 つの hook すべてがここを通る。
hook はユーザスコープに登録してあるため、dotfiles 以外のプロジェクトでも動く。
md を書く hook は、自前の `.textlintrc*` を持つプロジェクトではそちらのルールが正として譲る。
Issue / PR 本文の hook は譲らず、どの repo でも個人の規範を当てる（repo の設定はファイルを統べるもので、GitHub 上の本文は管轄しないため）。
サーバサイドの `body-lint.yml` はこのリポジトリでしか動かない。

- `PostToolUse`（`Write|Edit`）: md を書いた直後に検査し、指摘があればモデルへ差し戻す
  - 差し戻すのは `prh-writing-style.yml`、太字の禁止、一文一行だけ。ほかの規則は CI と `mise run md:lint` が指摘する
- `PreToolUse`（`Bash`）: `gh issue/pr create|edit|comment` の `--body-file` を投稿前に検査する
- `body-lint.yml`: Issue / PR 本文を投稿・編集のたびに検査し、コメントで報告する（CI は落とさない）

Issue / PR の本文は一時 md に書いて `--body-file` で渡す。
インライン `--body` はシェル文字列から本文を安全に取り出せないため hook が検査できない。

規範を変えるときは `.claude/rules/writing-style.md` と `.claude/prh-writing-style.yml` の両方を直す。
`--fix` は使わない（prh の `expected` は方針のヒントであって置換文字列ではない）。
一時的に外すときは `CLAUDE_TEXTLINT_DISABLE=1`、文書内の例外は `<!-- textlint-disable prh -->` で囲む。

### 書く前の文体契約

検査は書き終えたあとの網でしかない。
textlint が拾えるのは語の表層だけなので、文の組み立ては書き始める前に決めておく。
書く前と書く最中の決めごとは、`.claude/rules/writing-style.md` の「書く前と書くときの制約」にある。
このファイルは `~/.claude/rules` を通じて、すべてのプロジェクトが読み込む。

指摘されたら語だけ差し替えない。
検出された語は、文の組み立てが崩れている合図として出てくる。
該当する文を丸ごと書き直す。
