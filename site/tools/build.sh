#!/bin/sh
# Builds dist/ from public/: the page's links say __REPO__, __NAME__ and
# __SITE__, filled in here from site.env so no address is written into a
# page by hand. Wrangler runs this before `wrangler dev` and `wrangler
# deploy` (wrangler.jsonc's build.command); dist/ is what is published.
set -eu
cd "$(dirname "$0")/.."
. ./site.env
case "${APP_REPO:-}" in
  */*) ;;
  *) echo "site.env: APP_REPO must be the app's repository, as owner/name." >&2; exit 1 ;;
esac
case "${SITE:-}" in
  https://*) ;;
  *) echo "site.env: SITE must be the site's https:// address." >&2; exit 1 ;;
esac
NAME=${APP_REPO#*/}
# The download button: the release's disk image, from GitHub, or the list of
# releases while the site names none.
DMG="https://github.com/$APP_REPO/releases"
if [ -n "${RELEASE:-}" ]; then DMG="$DMG/download/$RELEASE/Scry-${RELEASE#v}.dmg"; fi
rm -rf dist
cp -R public dist
find dist -name .DS_Store -delete
python3 tools/vision.py vision.md dist/index.html
for f in dist/*.html; do
  sed -e "s|__REPO__|$APP_REPO|g" -e "s|__NAME__|$NAME|g" -e "s|__SITE__|$SITE|g" -e "s|__DMG__|$DMG|g" "$f" > "$f.tmp"
  mv "$f.tmp" "$f"
done
if grep -l '__[A-Z]*__' dist/*.html >&2; then
  echo "A placeholder above was left unfilled." >&2
  exit 1
fi
if [ -n "${RELEASE:-}" ]; then sh tools/release.sh "$RELEASE" dist; fi
