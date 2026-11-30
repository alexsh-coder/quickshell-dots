#
# ~/.bashrc
#

# If not running interactively, don't do anything
[[ $- != *i* ]] && return

alias ls='ls --color=auto'
alias grep='grep --color=auto'
PS1='[\u@\h \W]\$ '
export PATH="$HOME/.local/bin:$PATH"

# starship prompt (config: ~/.config/starship.toml)
command -v starship >/dev/null && eval "$(starship init bash)"

# cmatrix paints its background ANSI black (color0); make that see-through in kitty while it runs
cmatrix() {
    printf '\e]21;transparent_background_color1=#1e2026\e\\'
    command cmatrix "$@"
    printf '\e]21;transparent_background_color1\e\\'
}

# fastfetch greeting: only interactive kitty, once per window (not in nested shells)
if [[ $- == *i* && $TERM == xterm-kitty && -z $FASTFETCH_SHOWN ]] && command -v pixfetch >/dev/null; then
    export FASTFETCH_SHOWN=1
    # greeting: random pixel art from ~/Pictures/pixel-art; plain `fastfetch` keeps the Arch logo
    # Re-lay the greeting out on resize (text beside the art <-> art only), but only
    # while it is the sole thing on screen: the first command disarms it. Armed
    # before the greeting is drawn: tiling resizes the window as it opens.
    __ff_art=$(pixfetch --pick)  # pinned, so redraws keep this window's picture
    __ff_cmds=0 __ff_size=$(tput cols)x$(tput lines)
    PROMPT_COMMAND="((__ff_cmds++)); ${PROMPT_COMMAND}"
    __ff_winch() {
        # too late to redraw: drop the art so reflowed text does not slide under it
        if (( __ff_cmds > 1 )); then
            printf '\e_Ga=d,d=A\e\\'
            trap - WINCH
            return
        fi
        # let an animated resize settle: one redraw at the final size, not one per step
        local size=$(tput cols)x$(tput lines) now
        while sleep 0.06; now=$(tput cols)x$(tput lines); [[ $now != $size ]]; do size=$now; done
        [[ $size != $__ff_size ]] || return
        __ff_size=$size
        PIXFETCH_ART=$__ff_art PIXFETCH_REDRAW=1 pixfetch
        # readline does not repaint the prompt after the clear (none yet at startup)
        (( __ff_cmds )) || return 0
        local ps=${PS1@P}
        printf '%s' "${ps//[$'\001\002']/}"
    }
    trap __ff_winch WINCH
    PIXFETCH_ART=$__ff_art pixfetch
fi

# Claude Code on DeepSeek (key in ~/.config/deepseek/api-key)
ds() {
    ANTHROPIC_BASE_URL=https://api.deepseek.com/anthropic \
    ANTHROPIC_AUTH_TOKEN=$(cat ~/.config/deepseek/api-key) \
    ANTHROPIC_MODEL=deepseek-v4-pro \
    ANTHROPIC_DEFAULT_OPUS_MODEL=deepseek-v4-pro \
    ANTHROPIC_DEFAULT_SONNET_MODEL=deepseek-v4-pro \
    ANTHROPIC_DEFAULT_HAIKU_MODEL=deepseek-flash \
    CLAUDE_CODE_SUBAGENT_MODEL=deepseek-flash \
    CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 \
    claude "$@"
}

# Machine-local, untracked additions
[ -f ~/.bashrc.local ] && . ~/.bashrc.local

# Codex
alias cx='codex --dangerously-bypass-approvals-and-sandbox'
