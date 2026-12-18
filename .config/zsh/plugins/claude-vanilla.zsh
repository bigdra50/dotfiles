# ─── claude-vanilla ────────────────────────────────────────────
#
# 手持ちのプロンプト資産（CLAUDE.md、rules、auto memory、hooks、プラグイン、
# エージェント、MCP、Claude in Chrome、output style）を読ませず、素の Claude Code を起動する。
# 以前のモデル向けに整えた指示が、新しいモデルの足を引っ張っていないかを切り分けるのに使う。
#
# どのモードでも、認証、model、effort、permissions、language は通常どおり適用される。
# statusLine は --skills と --project でだけ表示される。
# safe mode は管理者設定（managed settings）の statusLine しか実行しないため。
# 既存のセッションを --resume すると、そのセッションに記録済みの文脈は残る。
# 親のプロセスから引き継いだ CLAUDE と ANTHROPIC で始まる環境変数は、どのモードでも claude へ渡さない。
#
# 検証:
#   python3 -m unittest scripts/tests/test_claude_vanilla.py            # 渡す引数の組み立て
#   CLAUDE_VANILLA_E2E=1 python3 -m unittest scripts/tests/test_claude_vanilla_e2e.py  # 実際に読み込まれる内容

# claude-vanilla [--skills] [--project] [--pstack] [claude の引数...]
#   指定なし   素の状態（公式の --safe-mode）
#   --skills   素の状態に ~/.claude/skills のスキルだけ加える（名前に my: が付く）
#   --project  個人の資産を外し、リポジトリの共有設定（CLAUDE.md、AGENTS.md、.claude/、.mcp.json）だけ読む
#   --pstack   ~/.config/claude-pstack の apm が展開した pstack と追加スキル（名前に my: が付く）、
#              mods/pstack-assist（Gemini エージェントを動かすツールと進行の表示）を読み、
#              system-prompt.md をシステムプロンプトの末尾に加える。--skills とは併用できない
#   それ以外の引数は claude へ渡す（例: claude-vanilla --skills --dangerously-skip-permissions -c）
claude-vanilla() {
    emulate -L zsh
    local skills=0 project=0 pstack=0
    local -a pass
    while (($#)); do
        case $1 in
            --skills) skills=1 ;;
            --project) project=1 ;;
            --pstack) pstack=1 ;;
            --)
                pass+=("$@")
                break
                ;;
            *) pass+=("$1") ;;
        esac
        shift
    done

    # どちらも my という名前のプラグインを作るので、同時には読めない
    if ((skills && pstack)); then
        print -u2 "claude-vanilla: --skills と --pstack は併用できない。pstack モードのスキルは ~/.config/claude-pstack/apm.yml で決める"
        return 2
    fi

    local pstack_root=${XDG_CONFIG_HOME:-$HOME/.config}/claude-pstack
    local pstack_tree=$pstack_root/apm_modules/cursor/plugins/harness/pstack/claude-code
    if ((pstack)) && [[ ! -f $pstack_tree/.claude-plugin/plugin.json ]]; then
        print -u2 "claude-vanilla: pstack が展開されていない。先に (cd $pstack_root && apm install --frozen) を実行する"
        return 1
    fi

    # 呼び出し元のシェルの環境は変えず、claude を起動する env にだけ -u で渡す
    local -a drop=(${(f)"$(_claude_vanilla_inherited_env)"}) unsets
    local name
    for name in $drop; do unsets+=(-u "$name"); done

    # 素の状態は公式の safe mode に任せる。
    # 無効化する対象は Anthropic 側が保守するので、資産の種類が増えても漏れない。
    if ((!skills && !project && !pstack)); then
        env "${unsets[@]}" claude --safe-mode "${pass[@]}"
        return
    fi

    # safe mode は --plugin-dir などで明示しても、スキルもリポジトリ設定も読まない。
    # そこで読み込み元（setting sources）を絞り、残したいものだけを明示的に足す。
    # CLAUDE_CONFIG_DIR も、親から引き継いだだけのものは使わない
    local config=$HOME/.claude
    if [[ -n ${CLAUDE_CONFIG_DIR-} ]] && ((!${drop[(Ie)CLAUDE_CONFIG_DIR]})); then
        config=$CLAUDE_CONFIG_DIR
    fi
    local cache=${XDG_CACHE_HOME:-$HOME/.cache}/claude-vanilla
    local sources= prefs
    ((project)) && sources=project
    # Chrome 連携は ~/.claude.json の既定値で有効になり、setting sources では外れない。
    # safe mode と同じく切っておき、後ろに --chrome を渡されたらそちらを優先する（後勝ち）
    local -a opts=(--setting-sources "$sources" --no-chrome)
    # auto memory と claude.ai コネクタも setting sources で絞れないので個別に切る
    local -a envs=(CLAUDE_CODE_DISABLE_AUTO_MEMORY=1 ENABLE_CLAUDEAI_MCP_SERVERS=false)
    if ((!project)); then
        # 読み込み元が空なら CLAUDE.md も MCP 設定も読まれないが、仕様変更に備えて二重に止める
        opts+=(--strict-mcp-config)
        envs+=(CLAUDE_CODE_DISABLE_CLAUDE_MDS=1)
    fi
    if prefs=$(_claude_vanilla_prefs "$config" "$cache"); then
        opts+=(--settings "$prefs")
    fi
    local -a off
    if ((skills)); then
        # 通常起動で skillOverrides により off にしているスキルは、ここでも外す
        if [[ -r $config/settings.json ]]; then
            off=(${(f)"$(jq -r '.skillOverrides // {} | to_entries[] | select(.value == "off") | .key' \
                "$config/settings.json")"})
        fi
        opts+=(--plugin-dir "$(_claude_vanilla_skills_plugin "$cache/skills-plugin" "$config/skills" "${off[@]}")")
    fi
    if ((pstack)); then
        # apm は pstack のスキルも .claude/skills へ平らに展開する。
        # そちらは相対リンクの先（docs/）を持たないので、pstack は apm_modules のツリーから読み、
        # .claude/skills からは pstack のスキルを外した残りだけを my として加える
        off=("$pstack_tree"/skills/*(N-/:t))
        opts+=(--plugin-dir "$pstack_tree")
        opts+=(--plugin-dir "$pstack_root/mods/pstack-assist")
        opts+=(--plugin-dir "$(_claude_vanilla_skills_plugin "$cache/pstack-extras-plugin" "$pstack_root/.claude/skills" "${off[@]}")")
        opts+=(--append-system-prompt-file "$pstack_root/system-prompt.md")
    fi
    env "${unsets[@]}" "${envs[@]}" claude "${opts[@]}" "${pass[@]}"
}

# 親のプロセスから引き継いだ、CLAUDE と ANTHROPIC で始まる環境変数の名前を 1 行に 1 つ返す。
# Claude のアプリや Claude Code のツールから起動すると、CLAUDE_CODE_CHILD_SESSION（会話を記録しない）や
# ANTHROPIC_BASE_URL（アプリの中継）が子プロセスへ渡る。
# 利用者の設定は残す。新しく起動した zsh が .zshenv の系列から同じ値で export するものを、利用者の設定とみなす。
# .zshrc で export した変数は利用者の設定とみなさない。非対話のシェルは .zshrc を読まないため。
# 親の Claude が settings.json の env から設定した変数も外れ、端末から起動したときと同じ環境になる。
_claude_vanilla_inherited_env() {
    emulate -L zsh
    local -a candidates=()
    local name
    for name in ${(k)parameters[(I)(CLAUDE|ANTHROPIC)*]}; do
        [[ ${parameters[$name]} == *export* ]] && candidates+=("$name")
    done
    # 候補が無ければ zsh を起動しない。起動すると .zshenv の系列を読むぶん時間がかかる（WSL で 50 ms ほど）
    ((${#candidates})) || return 0

    local -a base=(HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin)
    [[ -n ${USER-} ]] && base+=(USER="$USER")
    [[ -n ${LOGNAME-} ]] && base+=(LOGNAME="$LOGNAME")
    local probe='for n in ${(k)parameters[(I)(CLAUDE|ANTHROPIC)*]}; do
        [[ ${parameters[$n]} == *export* ]] && print -rN -- "$n=${(P)n}"
    done'
    local -A user
    local entry
    for entry in ${(0)"$(env -i "${base[@]}" "${commands[zsh]:-zsh}" -c "$probe" 2>/dev/null)"}; do
        user[${entry%%=*}]=${entry#*=}
    done
    for name in $candidates; do
        ((${+user[$name]})) && [[ ${user[$name]} == "${(P)name}" ]] && continue
        print -r -- "$name"
    done
}

# claude-pstack [claude の引数...]
#   pstack の効果を自前の資産と切り分けて試す起動モード。claude-vanilla --project --pstack に、
#   pstack の control-ui が使えるよう Claude in Chrome を有効にして起動する（--no-chrome を渡せば切れる）
claude-pstack() {
    claude-vanilla --project --pstack --chrome "$@"
}

# 個人の settings.json から、プロンプトや拡張を持ち込むキーを除いた写しを作り、そのパスを返す。
# 除くキーは safe mode が無効化する分類（hooks、プラグイン、MCP、output style、エージェント）に合わせてある。
# --settings は project の設定より優先されるので、--project で同じキーがあると個人の値が勝つ（通常起動とは逆）。
_claude_vanilla_prefs() {
    emulate -L zsh
    local src=$1/settings.json dst=$2/settings.json
    [[ -r $src ]] || return 1
    mkdir -p "$2" || return 1
    if ! jq 'del(.hooks, .enabledPlugins, .extraKnownMarketplaces, .mcpServers, .outputStyle, .agent)' \
        "$src" >"$dst.$$"; then
        rm -f "$dst.$$"
        print -u2 "claude-vanilla: $src を読めないため、個人設定を引き継がずに起動する"
        return 1
    fi
    mv -f "$dst.$$" "$dst"
    print -r -- "$dst"
}

# _claude_vanilla_skills_plugin <プラグインの置き場> <スキルのディレクトリ> [外すスキル名...]
# スキルのディレクトリを --plugin-dir で渡せる my という名前のプラグインに包み、そのパスを返す。
# 読み込み元からユーザー設定を外すとユーザースキルも読まれなくなるため、プラグインとして加え直す。
_claude_vanilla_skills_plugin() {
    emulate -L zsh
    local root=$1 skills=$2
    shift 2
    local -a off=("$@")
    local dir=$root/skills src name link
    local -A want
    mkdir -p "$root/.claude-plugin" "$dir"
    print -r -- '{"name": "my", "description": "skills wrapped by claude-vanilla"}' \
        >"$root/.claude-plugin/plugin.json"
    for src in "$skills"/*(N-/); do
        name=${src:t}
        [[ -f $src/SKILL.md ]] || continue
        ((${off[(Ie)$name]})) && continue
        want[$name]=$src
    done
    # 起動中の別セッションも同じディレクトリを読むので、作り直さずに差分だけ同期する
    for link in "$dir"/*(N@); do
        [[ ${want[${link:t}]-} == "$(readlink "$link")" ]] || rm -f "$link"
    done
    for name src in "${(@kv)want}"; do
        [[ -L $dir/$name ]] || ln -s "$src" "$dir/$name"
    done
    print -r -- "$root"
}
