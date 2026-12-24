# Where a release looks for updates, and the public half of the key they are
# signed with. Sourced by scripts/release.sh and scripts/appcast.sh.
#
# The private half is in the keychain of the Mac that makes releases, under
# the account below, and nowhere in this repository. Make the pair once with
#   vendor/sparkle/bin/generate_keys --account scry
# and put the public key it prints here. Every release after the first must
# be signed by the same key, or the app already installed refuses it.
UPDATE_FEED_URL="${SCRY_UPDATE_FEED_URL:-https://scryterm.com/appcast.xml}"
UPDATE_PUBLIC_KEY="${SCRY_UPDATE_PUBLIC_KEY:-}"
UPDATE_KEY_ACCOUNT="scry"
