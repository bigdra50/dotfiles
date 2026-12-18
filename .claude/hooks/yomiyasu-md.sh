#!/bin/bash
# PostToolUse hook (matcher: "Write|Edit"): 日本語の Markdown を書いたら、
# yomiyasu スキルで推敲するようモデルへ伝える（additionalContext）。
#
# block ではなく additionalContext にしている。推敲は textlint のような検出ではなく
# 書き直しの依頼で、作業を止めて差し戻す性質のものではないため。
#
# 同じファイルへの依頼はセッションにつき 1 回だけ。yomiyasu が最終稿を原文へ
# 書き戻すと、その Write でもこのフックが動くので、回数を絞らないと往復が止まらない。
#
# 対象から外すもの:
#   - Claude のメモリ、scratchpad、plans（人が読む文書ではない）
#   - CLAUDE.md、AGENTS.md、SKILL.md、.claude/ 配下の rules など指示のファイル（yomiyasu も対象外にしている）
#   - yomiyasu が作る抜き書き（*.material.*）
#   - 日本語（かな）を含まないファイル
#
# CLAUDE_YOMIYASU_HOOK_DISABLE=1 で無効化する。
set -uo pipefail

# 早期 exit する枝でも stdin は先に読み切る。読まずに抜けると呼び出し側が broken pipe を踏む。
INPUT=$(cat)

if [[ "${CLAUDE_YOMIYASU_HOOK_DISABLE:-0}" == "1" ]]; then
    exit 0
fi

FILE=$(printf '%s' "$INPUT" | jq -r '.tool_input.file_path // empty' 2>/dev/null)
SESSION_ID=$(printf '%s' "$INPUT" | jq -r '.session_id // empty' 2>/dev/null)
if [[ -z "$FILE" || -z "$SESSION_ID" ]]; then
    exit 0
fi
# Windows では file_path がバックスラッシュ区切りで届く
FILE="${FILE//\\//}"
case "$FILE" in
    *.md | *.markdown) ;;
    *) exit 0 ;;
esac
case "$FILE" in
    */.claude/projects/*/memory/* | */claude-[0-9]*/scratchpad/* | */.claude/plans/*) exit 0 ;;
    */.claude/* | */CLAUDE.md | */CLAUDE.local.md | */AGENTS.md | */SKILL.md) exit 0 ;;
    *.material.*) exit 0 ;;
esac
if [[ ! -f "$FILE" ]]; then
    exit 0
fi
# ひらがなかカタカナが無ければ日本語の文書ではない
if ! grep -q '[ぁ-んァ-ン]' "$FILE" 2>/dev/null; then
    exit 0
fi
case "$SESSION_ID" in
    */*) exit 0 ;;
esac

# shasum は perl 同梱で最小構成の Linux に無いことがあるため cksum へ落とす。
# どちらも取れなければ回数を数えられないので、依頼を出さない。
KEY=$(printf '%s' "$FILE" | { shasum 2>/dev/null || cksum 2>/dev/null; } | cut -d' ' -f1)
if [[ -z "$KEY" ]]; then
    exit 0
fi
MARK_DIR="${TMPDIR:-/tmp}/claude-yomiyasu/$SESSION_ID"
mkdir -p "$MARK_DIR" 2>/dev/null || exit 0
MARK="$MARK_DIR/$KEY"
if [[ -e "$MARK" ]]; then
    exit 0
fi
: >"$MARK" 2>/dev/null || exit 0

CONTEXT="$FILE を書きました。いまの作業がひと区切りついたら、このファイルを yomiyasu スキルで推敲してください（利用者がフックで yomiyasu を使うよう求めています）。
- 推敲の対象はこのファイルで、最終稿は原文の場所へ書き戻す（原文のファイルを更新する依頼として扱う）
- このファイルをまだ書き続ける途中なら、書き終えてから推敲する
- このファイルへの依頼はこのセッションで 1 回だけ出す。推敲で書き戻しても、もう一度は依頼しない"

jq -n --arg ctx "$CONTEXT" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $ctx}}'
exit 0
