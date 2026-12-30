# Updates

Scry can replace itself with a newer release, through
[Sparkle](https://sparkle-project.org). **Scry › Check for Updates…** looks
now; `update-checks = true` looks once a day. Until the config file says, Scry
asks on its second launch, and the answer goes in the file.

## How it works

1. Scry reads the feed, `https://scryterm.com/appcast.xml`: the newest
   version, its notes and where its zip is.
2. If the feed's build number is higher than the running app's, a window shows
   the notes and offers to install it.
3. Install downloads the zip, checks its signature, and unpacks it beside the
   app. **Install and Relaunch** then quits Scry the way ⌘Q does, so it asks
   about running programs and unsaved files, swaps the app and opens it again
   with the session restored.

Nothing is downloaded or installed without a click
(`SUAllowsAutomaticUpdates` is off): quitting a terminal stops what runs in it.

## Trust

Two signatures cover an update. Apple's Developer ID and notarization are for
macOS. The other is an Ed25519 key whose public half is in the installed app;
the feed and the zip must both be signed by it, and are checked before the zip
is unpacked. So whoever controls the website or the release page still cannot
give anyone an update. The private half is in the release Mac's keychain, under
the account `scry`.

If that key is lost, a zip signed by the same Developer ID can still carry a
new key, but the feed's signature cannot be made any more, and installed
copies refuse the feed for 20 days before falling back. Keep a backup:
`vendor/sparkle/bin/generate_keys --account scry -x <file>`.

The request for the feed carries what any download does: an address, and a
user agent naming Scry's and Sparkle's versions. Sparkle's system profile is
off.

## Which builds update

Only one whose Info.plist has `SUFeedURL` and `SUPublicEDKey`, which
`scripts/release.sh` adds when it signs with a Developer ID. A build from a
checkout, a test or `swift run` has no updater, no menu item and no switch in
Settings, so it never offers to replace what was just built.

## Making a release others can update to

1. `scripts/release.sh`, as in [building.md](../building.md#releasing).
2. `scripts/appcast.sh v0.1.0 notes.md` writes five files to `build/update`:
   the zip and the disk image under their release's name, their SHA-256s, a
   signed `appcast.xml` and [`install.sh`](installing.md).
3. Attach all five to the GitHub release.
4. Set `RELEASE` in `site/site.env` to its tag and merge that to `main`. The
   site's build fetches all but the disk image, checks that they belong
   together, and deploys them at once, so nothing is offered before it is
   there.

**The build number must go up.** Sparkle compares `CFBundleVersion`, the
commit count, and never the version people read. Two releases of one commit
are the same version to it, and a release from a branch with fewer commits
than the last is an older one.

**Never edit the feed by hand**: it is signed whole. Run `appcast.sh` again.

## Where it is

- `Sources/scry/AppUpdates.swift` starts Sparkle and carries the setting to
  it and the user's answer back. Only the `scry` target links the framework.
- `scripts/fetch-sparkle.sh` fetches the version pinned in
  `scripts/versions.sh` into `vendor/sparkle`, tools included.
- `scripts/bundle-app.sh` puts the framework in the app, without the XPC
  services, which only a sandboxed app needs. `release.sh` signs what is left
  from the inside out.
- `scripts/app/updates.sh` has the feed's address and the public key.

## Trying an update

`release.sh` and `appcast.sh` take `SCRY_UPDATE_FEED_URL`,
`SCRY_UPDATE_PUBLIC_KEY`, `SCRY_UPDATE_KEY_FILE` and
`SCRY_UPDATE_DOWNLOAD_URL`, for a throwaway key and a server on this Mac.
Give the test app another bundle identifier, or its answers go into the real
one's preferences, and an `http:` feed needs `NSAllowsLocalNetworking`.
