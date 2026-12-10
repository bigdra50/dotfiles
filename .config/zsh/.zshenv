export LANG=ja_JP.UTF-8
export LANGUAGE='ja'

# PATH/FPATH の重複排除 (.zshenv は zsh のネスト起動ごとに毎回評価されるため、
# 無条件 prepend だけだとエントリが恒久的に増殖する)
# NOTE: scalar 代入 (export PATH=...) 経由でも効かせるには配列とスカラーの両方に -U が必要
typeset -gU path PATH fpath FPATH

# Homebrew (macOS) — PATH は env.zsh の正準順序で管理し、ここでは FPATH のみ
if [[ -d /opt/homebrew ]]; then
  export FPATH="/opt/homebrew/share/zsh/site-functions:$FPATH"
fi

# WSL/Linux 固有設定
if [[ "$OSTYPE" == linux* ]]; then
  export GTK_IM_MODULE=fcitx
  export QT_IM_MODULE=fcitx
  export XMODIFIERS=@im=fcitx
  export DefaultIMModule=fcitx
  export LIBGL_ALWAYS_INDIRECT=1
  [[ -r /etc/resolv.conf ]] && export DISPLAY="$(awk '/nameserver/{print $2; exit}' /etc/resolv.conf):0.0"
fi
export EDITOR=nvim

# Roslyn LSP: Unity の .csproj (TargetFrameworkVersion v4.7.1) 用に Mono 参照アセンブリを指定
# macOS は Mono.framework、Linux は mono パッケージのパス。存在する場合のみ設定する
# (存在しないパスを FrameworkPathOverride に渡すと dotnet/Roslyn の解決が壊れるため)
case "$OSTYPE" in
  darwin*)
    export FrameworkPathOverride="/Library/Frameworks/Mono.framework/Versions/Current/lib/mono/4.7.2-api"
    ;;
  linux*)
    [[ -d /usr/lib/mono/4.7.2-api ]] && export FrameworkPathOverride="/usr/lib/mono/4.7.2-api"
    ;;
esac

# export XDG Base Directories
export XDG_CONFIG_HOME=$HOME/.config
export XDG_CACHE_HOME=$HOME/.cache
export XDG_DATA_HOME=$HOME/.local/share
export XDG_STATE_HOME=$HOME/.local/state

export CHEAT_CONFIG_PATH=$XDG_CONFIG_HOME/cheat/conf.yml
# ghcup を ~/.ghcup ではなく XDG の場所へ置く。ghc、cabal、hls の実行ファイルは ~/.local/bin に入る
export GHCUP_USE_XDG_DIRS=1

# mkdir XDG Base Directories
mkdir -p $XDG_CONFIG_HOME $XDG_CACHE_HOME $XDG_DATA_HOME $XDG_STATE_HOME $HOME/.local/{bin,src}

# fzf
if [ -e "$ZDOTDIR/plugins/fzf.zsh" ]; then
  export FZF_DEFAULT_COMMAND='rg --files --hidden --follow --glob "!.git/*"'; \
  export FZF_DEFAULT_OPTS='--height 40% --reverse --border';
fi

# 正準 PATH 順序 + 常時 export (非対話シェルにも必要な環境) を適用。
# login shell では path_helper 対策として $ZDOTDIR/.zprofile からも再 source される。
[[ -f "$ZDOTDIR/env.zsh" ]] && . "$ZDOTDIR/env.zsh"

# 常時層の関数 (gh のアカウント自動選択等)。関数は path_helper に影響されないため
# ここでの1回の source でよい。
[[ -f "$ZDOTDIR/func-core.zsh" ]] && . "$ZDOTDIR/func-core.zsh"

# 秘密情報は repo 外の ~/.zshenv_local に置く。$ZDOTDIR はこの repo へのリンクなので、
# その下に置くと .gitignore だけで公開を防ぐことになる。同じ変数は後に読む ~/.zshenv_local が勝つ。
[[ -e "$ZDOTDIR/.zshenv_local" ]] && . "$ZDOTDIR/.zshenv_local"
[[ -e "$HOME/.zshenv_local" ]] && . "$HOME/.zshenv_local"
