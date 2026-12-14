#!/usr/bin/env bash
# InsertKeys.tla を TLC で調べ、性質ごとの結果が期待どおりかを表に出す。
#   bash formal/check.sh
# TLA2TOOLS と JAVA で、tla2tools.jar と java の場所を指定できる。期待と違えば 1、TLC か Java が無ければ 2 で終わる。
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/tla"

TLC_VERSION=1.7.4
TLC_SHA256=936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88
jar=${TLA2TOOLS:-${XDG_CACHE_HOME:-$HOME/.cache}/tla2tools/tla2tools.jar}
java=${JAVA:-java}

if [[ ! -f $jar ]]; then
    echo "tla2tools.jar not found: $jar" >&2
    echo "Get v$TLC_VERSION from https://github.com/tlaplus/tlaplus/releases/download/v$TLC_VERSION/tla2tools.jar" >&2
    exit 2
fi
if [[ $(shasum -a 256 "$jar" | cut -d' ' -f1) != "$TLC_SHA256" ]]; then
    echo "note: $jar is not v$TLC_VERSION" >&2
fi
if ! "$java" -version >/dev/null 2>&1; then
    echo "Java not found: $java" >&2
    exit 2
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp InsertKeys.tla "$work"

R1=AcceptReplacesOnlyItsWord
R2=AcceptLosesNoKey
R3=EnterAfterFullNameBreaksLine
R4=SemicolonFollowsItsCall
R5=AnswerLosesNoKey

failed=0
runs=0
# check <表示名> <置き換える定数か -> <期待: holds|breaks> <性質>...
check() {
    local name=$1 change=$2 want=$3
    shift 3
    runs=$((runs + 1))
    local dir=$work/$runs out got
    mkdir "$dir"
    cp "$work/InsertKeys.tla" "$dir"
    sed -e '/^INVARIANTS/,$d' InsertKeys.cfg >"$dir/run.cfg"
    if [[ $change != - ]]; then
        sed -i.orig -e "s/^  ${change%% =*} = .*/  $change/" "$dir/run.cfg"
        # 定数の名前を間違えると、何も変えずに調べてしまう
        ! cmp -s "$dir/run.cfg" "$dir/run.cfg.orig" || { echo "no such constant: $change" >&2 && exit 1; }
    fi
    printf 'INVARIANTS\n' >>"$dir/run.cfg"
    printf '  %s\n' "$@" >>"$dir/run.cfg"
    out=$(cd "$dir" && "$java" -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers auto -metadir "$dir/states" -config run.cfg InsertKeys.tla 2>&1) || true
    if grep -q 'No error has been found' <<<"$out"; then
        got=holds
    elif grep -q 'Invariant .* is violated' <<<"$out"; then
        got=breaks
    else
        echo "$out" >&2
        exit 1
    fi
    local mark=ok
    [[ $got == "$want" ]] || { mark=UNEXPECTED && failed=$((failed + 1)); }
    printf '%-10s %-7s %-22s %s\n' "$mark" "$got" "$name" "$*"
}

check "current config" - holds $R1 $R2 $R3 $R4 $R5
# 判定を 1 つ外すと、それが守る性質が破れる。破れなければ、モデルが粗くて見つけられていない
check "RebuildMenu off" "RebuildMenu = FALSE" breaks $R1
check "AcceptAtOnce off" "AcceptAtOnce = FALSE" breaks $R2
check "BreakOnFullName off" "BreakOnFullName = FALSE" breaks $R3
check "SemicolonCheck paren" 'SemicolonCheck = "paren"' breaks $R4
check "FormatCheck off" "FormatCheck = FALSE" breaks $R5

if ((failed > 0)); then
    echo "$failed unexpected" >&2
    exit 1
fi
echo "all $runs as expected"
