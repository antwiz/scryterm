# Scry's way into zsh.
#
# zsh reads its own startup files from $ZDOTDIR, so Scry starts it with
# ZDOTDIR naming this folder. That brings zsh here and nowhere else: by the
# end of this file ZDOTDIR is the user's again, and zsh goes on to their
# .zprofile, .zshrc and .zlogin without knowing it was ever away.

# Kept in a variable because ZDOTDIR is about to change, and a global one
# because a function to hold it would also make every `typeset` in the user's
# .zshenv local to that function.
_scry_zsh_folder=$ZDOTDIR

# Tested for being set, not for being empty: with an empty ZDOTDIR zsh looks
# in /, and with none it looks in the home folder.
if (( ${+SCRY_ZSH_ZDOTDIR} )); then
    ZDOTDIR=$SCRY_ZSH_ZDOTDIR
    unset SCRY_ZSH_ZDOTDIR
else
    unset ZDOTDIR
fi

# From here to the end is one command, so zsh has parsed all of it before the
# user's file can define an alias that would change what it says. `builtin`
# does the same for functions, and the quotes for options such as
# SH_WORD_SPLIT.
{
    # zsh passes over a startup file that is not there, so this does too. The
    # `|| true` is for a file that sets ERR_EXIT: its last status is no
    # failure to zsh, but would be one coming from `source`.
    if [[ -r "${ZDOTDIR-$HOME}/.zshenv" && ! -d "${ZDOTDIR-$HOME}/.zshenv" ]]; then
        builtin source "${ZDOTDIR-$HOME}/.zshenv" || builtin true
    fi
} always {
    # An error in a startup file does not stop zsh reading the next one, and
    # should not stop it here.
    TRY_BLOCK_ERROR=0
    if [[ -o interactive ]]; then
        # Under zsh's own options and no aliases, whatever the user's file
        # chose. The functions it defines keep those options when they run.
        builtin emulate zsh -o no_aliases -c \
            'builtin source "$_scry_zsh_folder/scry-integration.zsh"'
    fi
    builtin unset _scry_zsh_folder
}
