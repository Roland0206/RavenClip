# Install and upgrade RavenClip

Use [RavenClip GitHub Releases](https://github.com/Roland0206/RavenClip/releases) when a build is available. The upstream `maccy` Homebrew cask does not install RavenClip. If Homebrew owns the old app, remove the cask before installing RavenClip so `brew upgrade` cannot reinstall upstream Maccy. Back up important history first.

## Verify the download

Download the ZIP and its matching `.sha256` from the same release. For `2.7.0-ravenclip.1`, run from the download directory:

```bash
shasum -a 256 -c RavenClip-2.7.0-ravenclip.1.zip.sha256
workdir=$(mktemp -d)
ditto -x -k RavenClip-2.7.0-ravenclip.1.zip "$workdir"
codesign --verify --deep --strict --verbose=2 "$workdir/RavenClip.app"
```

Check the signer against the release notes. Do not bypass Gatekeeper for an unverified file.

## Replace the installed app

1. If keeping history, turn off **Settings → Storage → Clear on quit** before quitting.
2. Quit the old app. Back up `/Applications/Maccy.app` (or the previous `RavenClip.app`) outside `/Applications`. Do not keep both registered as installed apps.
3. Copy the verified `RavenClip.app` into `/Applications` and open it.
4. Check **About RavenClip**, history, and preferences. If you use launch at login or paste, confirm that macOS still allows them after the rename.

The rename retains bundle ID `org.p0deje.Maccy` and the existing app-support and sandbox paths; it does not migrate or delete history. A build signed by a different team may need new permission grants. Do not install upstream Maccy alongside RavenClip: both use the same bundle ID.

Sparkle is disabled. Install later updates manually using the same verification steps.
