# The install script

```bash
curl -fsSL https://scryterm.com/install.sh | sh
```

installs the latest release, or replaces an older copy. `scripts/app/install.sh`
is the template; `scripts/appcast.sh` fills it in for each release.

## What it does

1. Checks for Apple silicon and the macOS the app asks for.
2. Picks the folder: where Scry already is, else `/Applications`, else
   `~/Applications` for someone who cannot write there. `SCRY_INSTALL_DIR`
   names another. It never asks for a password.
3. Downloads the zip, checks its SHA-256 and unpacks it in a hidden folder
   beside the app.
4. Checks the app's signature.
5. Moves the old copy aside and the new one in. Both are renames on one disk,
   so there is never half an app, and if the second fails the old copy goes
   back.

It stops, changing nothing, if that copy of Scry is running, is a newer
build, or is another app of the same name.

## Trust

macOS checks an app a browser downloaded before it first opens. What `curl`
fetches is not marked as downloaded, so that check never happens, and the
script makes it instead: the app must be notarized and signed by the team and
identifier the release was. The SHA-256 catches a damaged download; the
signature catches an app that is not ours under a matching hash.

Neither helps if the script itself is replaced: it is as safe as the site
that serves it.

Everything is in functions, and the last line calls `main`, so a script cut
short on its way does nothing.

## Keeping it current

The version, address, SHA-256, team, identifier and oldest macOS are read from
the release's zip, never typed. `appcast.sh` writes no installer for a zip that
is not notarized, since the script would refuse it.

## Trying it

Run `appcast.sh` with `SCRY_UPDATE_DOWNLOAD_URL` set to a server on this Mac,
and always set `SCRY_INSTALL_DIR`, or the copy you use is the one replaced.
