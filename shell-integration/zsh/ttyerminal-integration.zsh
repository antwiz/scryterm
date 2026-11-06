# ttyerminal's shell integration for zsh.
#
# Tells the terminal where each prompt, command and its output begins, how
# each command ended, and which directory the shell is in:
#
#   OSC 133;A  a prompt starts          OSC 133;C  the command starts running
#   OSC 133;B  the user's input starts  OSC 133;D  it ended, with its status
#   OSC 7      the working directory
#
# ttyerminal uses these to colour prompts apart from output, to celebrate or
# mourn a command, to name it in a tab, and to tell when an agent's turn
# ends. Loaded by the .zshenv beside this file; it can also be sourced from a
# .zshrc by hand, which is harmless when it is already loaded.

[[ -o interactive && -z "${_ttyterm_integrated-}" ]] || return 0
typeset -g _ttyterm_integrated=1
# Set while a command runs, so a prompt that follows no command (an empty
# line, Ctrl-C at the prompt) reports no exit status.
typeset -g _ttyterm_running=0

# Percent-encodes $1 byte by byte, leaving what URLs allow as is, into REPLY.
_ttyterm_encode() {
    emulate -L zsh
    setopt no_multibyte
    local c
    REPLY=
    for c in ${(s::)1}; do
        case $c in
            [A-Za-z0-9._~/-]) REPLY+=$c ;;
            *) builtin printf -v c '%%%02X' "'$c"; REPLY+=$c ;;
        esac
    done
}

_ttyterm_precmd() {
    local exit_status=$?
    if (( _ttyterm_running )); then
        builtin print -rn -- $'\e]133;D;'"$exit_status"$'\a'
        _ttyterm_running=0
    fi
    local REPLY
    _ttyterm_encode "$PWD"
    builtin print -rn -- $'\e]7;file://'"${HOST}${REPLY}"$'\a'
    builtin print -rn -- $'\e]133;A\a'
}

# Input starts where the line editor takes over, which is right after the
# prompt is drawn. Marked from there rather than inside PS1: prompt themes
# such as Powerlevel10k rebuild PS1 before every prompt, after this file's
# hooks have run, and a mark put in PS1 is gone by the time it is drawn.
_ttyterm_line_init() {
    builtin print -rn -- $'\e]133;B\a'
}

_ttyterm_preexec() {
    _ttyterm_running=1
    local REPLY
    _ttyterm_encode "$1"
    builtin print -rn -- $'\e]133;C;cmdline_url='"$REPLY"$'\a'
}

# Registered now, while .zshenv runs and before any .zshrc adds its own, so
# this precmd is first and reads the command's status before another hook
# can replace it.
builtin autoload -Uz add-zsh-hook
add-zsh-hook precmd _ttyterm_precmd
add-zsh-hook preexec _ttyterm_preexec

# The line editor is not loaded yet while .zshenv runs, and a hook added to it
# now is silently dropped, so that one waits for the first prompt.
_ttyterm_install_line_init() {
    add-zsh-hook -d precmd _ttyterm_install_line_init
    builtin unfunction _ttyterm_install_line_init
    builtin autoload -Uz add-zle-hook-widget
    add-zle-hook-widget line-init _ttyterm_line_init
}
add-zsh-hook precmd _ttyterm_install_line_init
