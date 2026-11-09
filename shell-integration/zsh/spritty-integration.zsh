# Spritty's shell integration for zsh.
#
# Tells the terminal where each prompt, command and its output begins, how
# each command ended, and which directory the shell is in:
#
#   OSC 133;A  a prompt starts          OSC 133;C  the command starts running
#   OSC 133;B  the user's input starts  OSC 133;D  it ended, with its status
#   OSC 7      the working directory
#
# Spritty uses these to colour prompts apart from output, to celebrate or
# mourn a command, to name it in a tab, and to tell when an agent's turn
# ends. Loaded by the .zshenv beside this file; it can also be sourced from a
# .zshrc by hand, which is harmless when it is already loaded.

[[ -o interactive && -z "${_spritty_integrated-}" ]] || return 0
typeset -g _spritty_integrated=1
# Set while a command runs, so a prompt that follows no command (an empty
# line, Ctrl-C at the prompt) reports no exit status.
typeset -g _spritty_running=0

# Percent-encodes $1 byte by byte, leaving what URLs allow as is, into REPLY.
_spritty_encode() {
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

_spritty_precmd() {
    local exit_status=$?
    if (( _spritty_running )); then
        builtin print -rn -- $'\e]133;D;'"$exit_status"$'\a'
        _spritty_running=0
    fi
    local REPLY
    _spritty_encode "$PWD"
    builtin print -rn -- $'\e]7;file://'"${HOST}${REPLY}"$'\a'
    builtin print -rn -- $'\e]133;A\a'
}

# Input starts where the line editor takes over, which is right after the
# prompt is drawn. Marked from there rather than inside PS1: prompt themes
# such as Powerlevel10k rebuild PS1 before every prompt, after this file's
# hooks have run, and a mark put in PS1 is gone by the time it is drawn.
_spritty_line_init() {
    builtin print -rn -- $'\e]133;B\a'
}

_spritty_preexec() {
    _spritty_running=1
    local REPLY
    _spritty_encode "$1"
    builtin print -rn -- $'\e]133;C;cmdline_url='"$REPLY"$'\a'
}

# Registered now, while .zshenv runs and before any .zshrc adds its own, so
# this precmd is first and reads the command's status before another hook
# can replace it.
builtin autoload -Uz add-zsh-hook
add-zsh-hook precmd _spritty_precmd
add-zsh-hook preexec _spritty_preexec

# The line editor is not loaded yet while .zshenv runs, and a hook added to it
# now is silently dropped, so that one waits for the first prompt.
_spritty_install_line_init() {
    add-zsh-hook -d precmd _spritty_install_line_init
    builtin unfunction _spritty_install_line_init
    builtin autoload -Uz add-zle-hook-widget
    add-zle-hook-widget line-init _spritty_line_init
}
add-zsh-hook precmd _spritty_install_line_init
