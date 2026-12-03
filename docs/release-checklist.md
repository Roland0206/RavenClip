# RavenClip release checklist

- Release: `2.7.0-ravenclip.1`
- Bundle short version: `2.7.0`
- Bundle build: `69`
- Bundle identifier: `org.p0deje.Maccy`

## Automated checks

- Run `scripts/verify-fork-release-config.sh`.
- Run full unit and UI test plan.
- Run `scripts/package-fork-release.sh`.
- Verify archived and packaged app with `codesign --verify --deep --strict`.
- Verify artifact checksum with `shasum -a 256 -c`.

## Human regression

From installed `/Applications/RavenClip.app`, record pass/fail for:

- RavenClip name, app icon, Maccy attribution, and source links in About.

- Archive paging and exact/fuzzy/regexp search.
- Duplicate replacement metadata and preview cleanup.
- Sidebar image preview, rapid selection, dimensions, and HEX swatch preference.
- Popup placement at each active-screen edge and above browser autofill.
- OCR text copy without duplicate history entry.
- Pin availability for visible and archived items.
- Restart persistence for history and settings.
- Launch at login.

## Publication guardrails

- Publish archive and checksum only to `Roland0206/RavenClip`.
- Never write release, appcast, tag, push, or metadata to `p0deje/Maccy`.
- Require explicit human authorization before push or release publication.
- Keep automatic updates disabled unless future release introduces fork-owned signed appcast.
