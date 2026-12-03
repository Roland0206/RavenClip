# Upstream backports

These changes follow the actual patches in `p0deje/Maccy`, rather than merging upstream wholesale. Custom SQLite history, ranking, sidebar/window placement, privacy defaults, and manual-update policy remain intact.

## Released fixes (2.7.1)

- [42a06ba](https://github.com/p0deje/Maccy/commit/42a06bafbade9a5f2480f3d45c5c4415b8f8a61a): correct collection indices when choosing the nearest unselected item; prefer the following item on ties. Upstream regression cases are included.
- [e8a3ab3](https://github.com/p0deje/Maccy/commit/e8a3ab30c31f97afc4766fcf5c5a25e7f8f5c268): disable hit testing on closed slideouts so hidden previews cannot intercept history hover/clicks.
- [3c19284](https://github.com/p0deje/Maccy/commit/3c19284adffaba26467df3c87d454132126259fe): pass captured modifier flags through selection and paste-stack APIs. All popup, click, submit, keyboard, and intent callers are updated. In this fork the delayed keyboard-shortcut path also snapshots flags before its delay. The shared helper lives in the existing `ModifierFlags+Description.swift` compilation unit.
- [0db87c7](https://github.com/p0deje/Maccy/commit/0db87c72fd97f421d807d68e9e5d8fe1bed98620): disable global registration of the preview shortcut, including after shortcut changes; popup-local handling remains.

## Released fixes (2.8.0)

- [b2a7c41](https://github.com/p0deje/Maccy/commit/b2a7c413f): observe pin and title changes without retaining history decorators.
- [49f28db](https://github.com/p0deje/Maccy/commit/49f28dbb7): stop at the first matching history item for menu-bar text and initial selection instead of filtering all visible items.
- [39e0ba5](https://github.com/p0deje/Maccy/commit/39e0ba5e8): strip `U+FFFC` from display titles before layout, including highlighted titles, without changing stored titles or clipboard contents.

## Upstream master enhancements

- [8360935](https://github.com/p0deje/Maccy/commit/8360935b7355c5c70b940e7a4a00327cfc28f7f3): skip image title regeneration when special-symbol display changes, preserving recognized text and avoiding redundant OCR.
- [0790189](https://github.com/p0deje/Maccy/commit/07901894d7f537b541a9ebd5846b31707a0cda2e): lazily format the original encoded image byte count and display it in preview. English/German labels are included.
- [a2055c3](https://github.com/p0deje/Maccy/commit/a2055c34ea5208fc0344b70e1d9b79b6ebbad3c9): keep security-scoped access open while inspecting an app selected outside `/Applications`, then release access with `defer`.
- [f64c6fc](https://github.com/p0deje/Maccy/commit/f64c6fc62688c517cb774f1af4af3e3087a5d648): exclude both Safari/WebKit archive types during new clipboard capture, retaining existing dynamic/Microsoft exclusions. The fork exposes an injectable pasteboard for isolated native capture tests.

**Not imported:** upstream's migration deleting previously stored unpersistable contents. No existing clipboard/archive data is purged. The custom SQLite archive already restricts stored representations to enabled types.

## RavenClip adaptations

- [f26dfbbc8](https://github.com/p0deje/Maccy/commit/f26dfbbc8): move the lead selection to a remaining row after removing a row from multi-select.
- [f0b571e32](https://github.com/p0deje/Maccy/commit/f0b571e32): omit shortcuts for empty or unmappable keys; empty still means pinned in SQLite.
- [VoiceOver improvements](https://github.com/p0deje/Maccy/pull/1448): group history row semantics, announce keyboard selection, label icon-only actions, and hide inactive controls from accessibility navigation.
- [d21175f57](https://github.com/p0deje/Maccy/commit/d21175f57), [b0e0f9d6e](https://github.com/p0deje/Maccy/commit/b0e0f9d6e), and [74ac00bb2](https://github.com/p0deje/Maccy/commit/74ac00bb2): edit pin names and shortcuts in place and reorder pins in SQLite. Metadata edits preserve plain text, rich text, and original payloads. Keep Settings → Pins only for the legacy store.
- [69ef58d5d](https://github.com/p0deje/Maccy/commit/69ef58d5d): build popup preview content only while the slideout is opening, open, or closing.

## Verification and limits

Focused checks exercise upstream nearest-item cases, real isolated NSPasteboard filtering, dynamic/disabled type handling, native preview rendering, original image byte counts, retained image titles after symbol changes, and explicit copy modifiers across an asynchronous boundary. The modifier test preserves/restores clipboard contents and never injects a paste event.

Live accurate OCR was attempted with a generated `MACCY 2048` image, not a mock. On the current macOS 27.0.1 host, Vision reports missing valid E5 bundles under the system TextRecognition model resources. The app test produced no recognized text within 10 seconds; a bounded standalone accurate CPU-only request also stalled, while fast OCR recognized the same image. No OS/model repair or production fallback was silently added.

**Deferred by operator decision:** [0dd5478](https://github.com/p0deje/Maccy/commit/0dd54788f45bfd1c11937af87f3f9a194e397beb), accurate Vision OCR with automatic language detection, is not included. Existing fast OCR and its opt-in setting are retained. The unsuccessful live check is not presented as passing OCR coverage; the test for this deferred feature is not part of the default suite. Revisit after the host's accurate-mode model runtime is working.

Sandbox app-picker interaction and the closed-slideout/global-shortcut fixes still require operator UI confirmation; source parity and successful builds are not that confirmation.
