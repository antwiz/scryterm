# Scry's way into bash.
#
# bash takes the name of an interactive shell's startup file on its command
# line (--rcfile), and reads it instead of the user's. So this file reads
# theirs, the ones bash would have, and then loads the integration.
#
# bash ignores --rcfile in a login shell, so Scry starts an ordinary one and
# says in SCRY_BASH_STARTUP which of the two was wanted: "login" or
# "interactive".

_scry_startup=${SCRY_BASH_STARTUP-}
unset SCRY_BASH_STARTUP

# One command from here to the end, so that bash has parsed all of it before
# the user's files define an alias. Not in a function: a `declare` in their
# files would be local to it.
{
    if [ "$_scry_startup" = login ]; then
        if [ -r /etc/profile ]; then builtin source /etc/profile; fi
        # The first that can be read, and only that one, as bash does.
        if [ -r ~/.bash_profile ]; then
            builtin source ~/.bash_profile
        elif [ -r ~/.bash_login ]; then
            builtin source ~/.bash_login
        elif [ -r ~/.profile ]; then
            builtin source ~/.profile
        fi
    elif [ -r ~/.bashrc ]; then
        builtin source ~/.bashrc
    fi

    # Last, because the prompt and PROMPT_COMMAND it adds to are set in the
    # files above. Aliases are off while it is read: bash would expand the
    # user's inside its functions.
    if builtin shopt -q expand_aliases; then
        builtin shopt -u expand_aliases
        builtin source "${BASH_SOURCE[0]%/*}/scry-integration.bash"
        builtin shopt -s expand_aliases
    else
        builtin source "${BASH_SOURCE[0]%/*}/scry-integration.bash"
    fi
    builtin unset _scry_startup
}
