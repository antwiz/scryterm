# Scry's shell integration for bash, 3.2 (the one macOS ships) and later.
#
# Tells the terminal where each prompt, command and its output begins, how
# each command ended, and which directory the shell is in:
#
#   OSC 133;A  a prompt starts          OSC 133;C  the command starts running
#   OSC 133;B  the user's input starts  OSC 133;D  it ended, with its status
#   OSC 7      the working directory
#
# Loaded by the startup.bash beside this file; it can also be sourced at the
# end of a .bashrc by hand, which is harmless when it is already loaded.

case $- in *i*) ;; *) return 0 ;; esac
[ -z "${_scry_integrated-}" ] || return 0
_scry_integrated=1
# The command that sets the DEBUG trap, when it needs setting.
_scry_arm=
# Set from the end of a prompt until a command is seen to start.
_scry_ready=0
# Set while a command runs, so a prompt that follows no command (an empty
# line, Ctrl-C at the prompt) reports no exit status.
_scry_running=0
# The number of the newest line in the history when the prompt was drawn.
_scry_history=0

# Writes to the terminal itself: the trap below runs with the redirections of
# the command it is about, and `for … done > file` would get a mark in the file.
_scry_tell() {
    { builtin printf '\033]%s\a' "$1" >/dev/tty; } 2>/dev/null
}

# Percent-encodes $1 byte by byte, leaving what URLs allow as is, into
# _scry_encoded.
_scry_encode() {
    # In the C locale a character is a byte.
    local LC_ALL=C text=$1 c code i
    _scry_encoded=
    for ((i = 0; i < ${#text}; i++)); do
        c=${text:i:1}
        case $c in
            [A-Za-z0-9._~/-]) ;;
            # A byte past 127 comes back negative from bash 3.2.
            *)
                builtin printf -v code '%d' "'$c"
                builtin printf -v c '%%%02X' "$((code & 255))"
                ;;
        esac
        _scry_encoded+=$c
    done
}

# The newest line in the history: its number in _scry_number, its text in
# _scry_line.
_scry_read_history() {
    local entry
    # Quoted against the user's aliases: bash 3.2 parses what is in $(…) each
    # time it runs, not when the function is read.
    entry=$(HISTTIMEFORMAT='' \builtin history 1 2>/dev/null)
    # The number, right-aligned, then a mark or a space, a space, the line.
    entry=${entry#"${entry%%[! ]*}"}
    _scry_number=${entry%%[!0-9]*}
    _scry_line=${entry#"$_scry_number"}
    _scry_line=${_scry_line:2}
    _scry_number=${_scry_number:-0}
}

# Runs first in PROMPT_COMMAND, to read the command's status before anything
# replaces it, and returns it for whatever comes after.
_scry_precmd() {
    local exit_status=$?
    _scry_ready=0
    if [ "$_scry_running" = 1 ]; then
        _scry_tell "133;D;$exit_status"
        _scry_running=0
    fi
    local _scry_encoded
    _scry_encode "$PWD"
    _scry_tell "7;file://${HOSTNAME-}$_scry_encoded"
    # After a resize bash redraws the last line of its prompt and no more, so
    # the terminal must keep the lines above it.
    _scry_tell '133;A;redraw=last'
    return "$exit_status"
}

# Runs near the end of PROMPT_COMMAND, given what `trap -p DEBUG` prints.
#
# bash has no hook for when its line editor starts, so the mark for that is
# the end of the prompt itself, put back here because prompt themes rebuild
# PS1 every time.
_scry_prompt_ready() {
    local _scry_number _scry_line command
    case ${PS1-} in
        *'\[\e]133;B\a\]') ;;
        *) PS1=${PS1-}'\[\e]133;B\a\]' ;;
    esac
    _scry_read_history
    _scry_history=$_scry_number

    # What sets our DEBUG trap, or nothing where it is set. A trap of the
    # user's runs after ours, and its status is still the trap's: `trap -p`
    # prints it quoted, as a command that would set it, so reading that back
    # as words gives the command. Passing $_ along is what leaves it as it
    # was: it is the last argument of the last command.
    case $1 in
        *_scry_debug*) _scry_arm= ;;
        *)
            eval "command=(${1#trap -- })"
            command='_scry_debug "$_"'${command:+$'\n'$command}
            builtin printf -v _scry_arm '\\builtin trap -- %q DEBUG' "$command"
            ;;
    esac
}

# Runs before every simple command, from the DEBUG trap. The first one after
# a prompt is the start of what the user entered.
_scry_debug() {
    [ "$_scry_ready" = 1 ] || return 0
    # Set while completing a word or running a key's command: not a command
    # of the user's.
    [ -z "${COMP_LINE-}${READLINE_LINE-}" ] || return 0
    _scry_ready=0
    # An empty line runs no command, and the next to come by is the start of
    # PROMPT_COMMAND.
    case ${PROMPT_COMMAND-} in "$BASH_COMMAND"*) return 0 ;; esac
    _scry_running=1

    # BASH_COMMAND is only the first command of a line, so the line comes
    # from the history. It is there only if the history grew by exactly one:
    # HISTCONTROL can keep a line out, and a multi-line command can be stored
    # as several. Then no line is given, rather than an earlier or a partial
    # one. Neither is a very long one, which takes too long to encode here.
    local _scry_number _scry_line _scry_encoded
    _scry_read_history
    if [ "$_scry_number" -eq "$((_scry_history + 1))" ] && [ "${#_scry_line}" -le 4096 ]; then
        _scry_encode "$_scry_line"
        _scry_tell "133;C;cmdline_url=$_scry_encoded"
    else
        _scry_tell '133;C'
    fi
    return 0
}

# From bash 5.1 PROMPT_COMMAND may be an array, each element run in turn;
# before that only the first element of one is. Assigning to the name sets
# the first either way.
_scry_install() {
    # The trap is set here, at every prompt, because bash keeps the DEBUG trap
    # out of functions and sourced files and puts the user's back after them:
    # one set in this file would be gone at its end. Setting it runs it, so
    # _scry_ready comes last. Quoted against aliases, as this is parsed each
    # time it runs.
    local last='_scry_prompt_ready "$(\builtin trap -p DEBUG)"
\builtin eval "$_scry_arm"
_scry_ready=1'
    # Newlines, since the user's may end in a semicolon or a comment.
    PROMPT_COMMAND="_scry_precmd${PROMPT_COMMAND:+$'\n'$PROMPT_COMMAND}"
    case "$((BASH_VERSINFO[0] * 100 + BASH_VERSINFO[1] >= 501)) $(declare -p PROMPT_COMMAND)" in
        '1 declare -a'*) PROMPT_COMMAND+=("$last") ;;
        *) PROMPT_COMMAND+=$'\n'$last ;;
    esac
}
_scry_install
unset -f _scry_install
