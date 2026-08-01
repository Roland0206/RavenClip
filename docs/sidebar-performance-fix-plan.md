# Sidebar performance fix plan

Plan for fixing three reported symptoms in the popup/sidebar UI:

1. **Navigating history items (arrow keys / hover) is laggy**, especially with the preview slideout open.
2. **The sidebar feels delayed when opened via the global shortcut.**
3. General sluggishness when resizing / animating the slideout.

Root causes were traced by code inspection on `master` (d5fa37a). Each phase below is
independently shippable and ordered by expected impact. Phases 1 and 2 should remove most
of the perceptible lag.

---

## Root cause summary

| # | Cause | Where | Symptom |
|---|-------|-------|---------|
| 1 | Preview pane re-decodes clipboard payloads on the main thread on every selection change | `HistoryItem.image` / `previewableText`, `HistoryItemDecorator.text`, `PreviewItemView` | Navigation lag with slideout open |
| 2 | Every keypress invalidates every visible list row | `HistoryItemView.visualIndex` reads `navigator.isMultiSelectInProgress` (computed from `selection`) | Navigation lag always |
| 3 | Full-screen-size image resize runs on `@MainActor` | `HistoryItemDecorator.generatePreviewImage()` | Freezes when arrowing over images |
| 4 | Preview auto-open waits `previewDelay` = 1500 ms by default | `Defaults.Keys.previewDelay`, `SlideoutController.startAutoOpen()` | "Sidebar opens late" |
| 5 | Synchronous full layout + resize dance on popup open | `FloatingPanel.open`, `Popup.needsResize` task, `verticallyResize` | Delay after shortcut |
| 6 | UserDefaults written on every mouse-move during resize | `AppState` width-setter callbacks, `FloatingPanel.windowWillResize` | Sluggish divider/window resize |

---

## Phase 1 — Cache preview content on `HistoryItemDecorator`

**Problem.** `SlideoutContentView` re-renders on every `leadHistoryItem` change and rebuilds
`PreviewItemView`. That body evaluation is expensive because nothing is memoized:

- `PreviewItemView` calls `item.hasImage` → `HistoryItem.image` → `NSImage(data:)` over the
  full clipboard payload **on every render** (`Maccy/Models/HistoryItem.swift:162`).
- `item.text` (`Maccy/Observables/HistoryItemDecorator.swift:51`) recomputes
  `HistoryItem.previewableText` each time. For RTF/HTML items this parses
  `NSAttributedString(rtf:)` / `NSAttributedString(html:)` on the main thread
  (`Maccy/Models/HistoryItem.swift:118-132`). The HTML initializer round-trips through WebKit
  and can cost 50–200 ms per call.
- `Text(item.text)` then lays out up to 10,000 characters per keypress.

**Fix.**

1. In `HistoryItemDecorator`, replace the computed `text` and `hasImage` with stored values:
   - `let hasImage: Bool` — computed once in `init` from `item.imageData != nil`
     (checks content types only; avoid the decoding `image` accessor).
   - `private(set) lazy var previewText: String` — computed on first access
     (`item.previewableText.shortened(to: 10_000)`). Lazy keeps popup-open cost at zero
     for items whose preview is never shown.
2. Update `PreviewItemView` to use the stored properties. No behavior change: title/pin
   synchronization already goes through separate stored properties.
3. Invalidate the cache in the one place item content can change while decorated:
   `History.add` duplicate-merge path replaces the decorator entirely (new
   `HistoryItemDecorator` is created), so no explicit invalidation is needed — verify this
   assumption in review and document it next to the cached properties.
4. `PreviewItemView` also reads `item.application` (computed, calls
   `NSWorkspace.urlForApplication` every render — a Launch Services lookup). Cache it the
   same way (`lazy var`).

**Files.**
- `Maccy/Observables/HistoryItemDecorator.swift`
- `Maccy/Views/PreviewItemView.swift`

**Acceptance.** Arrow-key navigation over large text/RTF/HTML items with the slideout open
shows no dropped key repeats; Instruments Time Profiler shows no
`NSAttributedString(html:)` / `NSImage(data:)` frames under `PreviewItemView.body`.

---

## Phase 2 — Stop whole-list invalidation on selection change

**Problem.** Every arrow key replaces `navigator.selection`
(`Maccy/Observables/NavigationManager.swift:14`). Each visible row's
`HistoryItemView.body` reads `appState.navigator.isMultiSelectInProgress` via
`visualIndex` (`Maccy/Views/HistoryItemView.swift:11-16`). Because
`isMultiSelectInProgress` is *computed* from `selection`, Observation tracks the underlying
`selection` property — so **every visible row re-renders on every keypress**, not just the
two rows whose highlight changed. In fill-height sidebar mode that is 40–60 row bodies per
keypress, each rebuilding `ListItemView`, running `ColorImage.from(title)`
(`NSColor(hexString:)` parse), hashing `AttributedString`, etc.

**Fix.**

1. In `NavigationManager`, convert `isMultiSelectInProgress` into a **stored** property,
   recomputed whenever `selection` or `isManualMultiSelect` change:

   ```swift
   private(set) var isMultiSelectInProgress = false

   var isManualMultiSelect: Bool = false {
     didSet { updateMultiSelectFlag() }
   }

   var selection: Selection<HistoryItemDecorator> = Selection() {
     willSet { /* existing selectionIndex bookkeeping */ }
     didSet { updateMultiSelectFlag() }
   }

   private func updateMultiSelectFlag() {
     let newValue = isManualMultiSelect || selection.count > 1
     if newValue != isMultiSelectInProgress {
       isMultiSelectInProgress = newValue
     }
   }
   ```

   With `@Observable`, rows then only re-render when the flag actually flips
   (entering/leaving multi-select), which is rare.
2. Audit the other readers — `AppState.select()` and `HoverSelectionModifier` — they read
   the value imperatively (not in a tracked body), so they are unaffected.
3. While in `HistoryItemView`: `ColorImage.from(item.title)` is called on every row render
   (`Maccy/Views/HistoryItemView.swift:66`). Move it into `HistoryItemDecorator` as a
   `lazy var accessoryImage: NSImage?` so the hex-parse + NSImage draw happens once per
   item instead of once per render.
4. Optional (measure first): the per-keypress `.task(id: appState.navigator.scrollTarget)`
   in `Maccy/Views/HistoryListView.swift:113-123` sleeps 10 ms and calls `proxy.scrollTo`
   even when the selected row is already fully visible. If profiling still shows cost here,
   skip `scrollTo` when the target is on-screen (track visible ids via `onAppear`/
   `onDisappear` on rows, or accept the simpler fix of only scrolling when selection moved
   by keyboard).

**Files.**
- `Maccy/Observables/NavigationManager.swift`
- `Maccy/Observables/HistoryItemDecorator.swift`
- `Maccy/Views/HistoryItemView.swift`
- `Maccy/Views/HistoryListView.swift` (optional item 4)

**Acceptance.** With Instruments (SwiftUI template, "View Body" instrument): pressing an
arrow key re-evaluates ≤ 4 `HistoryItemView` bodies (old row, new row, and their
`selectionAppearance` neighbors), not the full visible list. Multi-select behavior
(⌘-click, extend-selection shortcuts, paste stack) unchanged.

---

## Phase 3 — Move preview image generation off the main actor

**Problem.** `generatePreviewImage()` and `generateThumbnailImage()` are `@MainActor` and
call `NSImage.resized(to:)` (`Maccy/Observables/HistoryItemDecorator.swift:127-141`), which
draws with `imageInterpolation = .high` into an image the size of the **entire screen**
(`previewImageSize` = `NSScreen.visibleFrame.size`,
`Maccy/Observables/HistoryItemDecorator.swift:13`). Arrowing over a few screenshots with
the slideout open serially blocks the main thread for the decode + high-quality redraw of
each one. `AsyncView` awaits the task, but the *work itself* still runs on the main actor.

**Fix.**

1. Rework generation to do the heavy work off the main actor:

   ```swift
   func asyncGetPreviewImage() async -> NSImage? {
     if let previewImage { return previewImage }
     guard let data = item.imageData else { return nil }
     let target = Self.previewImageSize
     let image = await Task.detached(priority: .userInitiated) {
       Self.downsampledImage(data: data, to: target)   // CGImageSource-based
     }.value
     previewImage = image   // main-actor hop for the stored property
     return image
   }
   ```

2. Implement `downsampledImage(data:to:)` with `CGImageSourceCreateThumbnailAtIndex`
   (`kCGImageSourceCreateThumbnailFromImageAlways` + `kCGImageSourceThumbnailMaxPixelSize`).
   This decodes and scales in one pass, never materializes the full-resolution bitmap, and
   is safe off the main thread (unlike drawing into `NSImage` with lock-focus semantics).
   Replace the body of `NSImage.resized(to:)` usage for previews/thumbnails; keep the
   existing aspect-fit "never upscale" behavior.
3. Apply the same treatment to `generateThumbnailImage()` (row thumbnails currently also
   resize on the main actor from `ensureThumbnailImage()` during scroll).
4. Keep task bookkeeping (`previewImageGenerationTask`) so duplicate requests coalesce and
   `cleanupImages()` still cancels correctly. Cancel the in-flight preview generation when
   `leadHistoryItem` changes before it finishes (check `Task.isCancelled` after the
   detached work).

**Files.**
- `Maccy/Observables/HistoryItemDecorator.swift`
- `Maccy/Extensions/NSImage+Resized.swift` (add downsampling helper; keep old API for other callers)

**Acceptance.** Holding ↓ through a history of large screenshots with the slideout open
keeps key-repeat smooth; main-thread time per selection change < 5 ms in Time Profiler.

---

## Phase 4 — Debounce preview updates during rapid navigation

**Problem.** Even with phases 1–3, the slideout still rebuilds `PreviewItemView` once per
traversed item when holding an arrow key — laying out large `Text`, starting image tasks
that are immediately obsolete.

**Fix.**

1. In `SlideoutContentView`, render from a debounced copy of the lead item instead of
   `appState.navigator.leadHistoryItem` directly:

   ```swift
   @State private var displayedItem: HistoryItemDecorator?

   .task(id: appState.navigator.leadHistoryItem?.id) {
     try? await Task.sleep(for: .milliseconds(80))
     guard !Task.isCancelled else { return }
     displayedItem = appState.navigator.leadHistoryItem
   }
   ```

   `.task(id:)` auto-cancels on each change, so only the item the user settles on
   (80 ms without a further change) is rendered. First selection after opening should
   bypass the delay (render immediately when `displayedItem == nil`) so the pane doesn't
   look empty on open.
2. Keep the metadata footer (dates, app, copy count) in the same debounced update so the
   pane changes atomically.

**Files.**
- `Maccy/Views/SlideoutContentView.swift`

**Acceptance.** Holding ↓ scrolls the list at full key-repeat rate; the preview pane
updates only when movement pauses. Single keypresses still feel immediate (≤ 1 frame of
visible delay is acceptable at 80 ms — tune between 50–100 ms by feel).

---

## Phase 5 — Fix the "delayed opening" of the sidebar

Two independent issues:

### 5a. Preview auto-open delay (configuration, biggest perceived delay)

`Defaults[.previewDelay]` defaults to **1500 ms**
(`Maccy/Extensions/Defaults.Keys+Names.swift:93`). After the popup opens (and after every
selection change), `SlideoutController.startAutoOpen()` sleeps that long before sliding the
preview out. This reads as "the sidebar takes 1.5 s to open".

1. Lower the default to **200 ms** for this fork (`previewDelay` key). Existing users who
   already persisted 1500 will keep it, so also decide: either migrate stored `1500` →
   `200` once (one-line check at startup), or leave persisted values alone and only change
   the default. Recommendation: migrate, since 1500 was inherited, not chosen.
2. The auto-open triggered by `scenePhase` activation (`HistoryListView.onChange`) and the
   one triggered by `leadHistoryItem.didSet` both funnel through `startAutoOpen()`; no code
   change needed beyond the default.
3. Manual toggles (`togglePreview` via shortcut) already bypass the delay — verify with a
   UI test that the shortcut opens the slideout in the same run loop turn.

### 5b. Synchronous open + post-open resize settling

`FloatingPanel.open` (`Maccy/FloatingPanel.swift:74-92`) calls `setFrame(_, display: true)`
which forces a full synchronous layout/draw of the hierarchy before the window is shown.
Then key-window activation flips `scenePhase` → selects the first item (whole-list
invalidation, fixed by phase 2) → `Popup.needsResize` task sleeps 10 ms → `verticallyResize`
runs a 0.2 s window animation. Net effect: the panel appears late and then visibly settles.

1. Change `setFrame(sidebarFrame, display: true)` to compute the correct final frame
   *before* ordering front, and pass `display: false` (the window server will display on
   `orderFrontRegardless`); measure — if this loses the pre-drawn first frame, keep
   `display: true` but make sure phases 1–2 have made that layout cheap.
2. In sidebar mode with `sidebarSize == .fillAvailableSpace` the height is fixed by the
   screen; skip the `needsResize` → `verticallyResize` round-trip entirely when the
   computed height equals the current height (early-return in `Popup.resize(height:)` when
   `abs(current - new) < 1`).
3. The height-settling animation on open (0.2 s in `verticallyResize`,
   `Maccy/FloatingPanel.swift:141-145`) should be skipped when the panel has just been
   opened (first `resize` after `open`): set the frame directly with no
   `NSAnimationContext` group. Track "just opened" with a flag set in `open()` and cleared
   after the first resize.

**Files.**
- `Maccy/Extensions/Defaults.Keys+Names.swift`
- `Maccy/FloatingPanel.swift`
- `Maccy/Observables/Popup.swift`

**Acceptance.** Time from global-shortcut keyDown to first visible frame < 100 ms
(measure with `CACurrentMediaTime()` logging at `handleFirstKeyDown` and in
`windowDidBecomeKey`); no visible post-open height jump; preview slides out ~200 ms after
open instead of 1.5 s.

---

## Phase 6 — Throttle persistence and cheap wins during resize

**Problem.** During divider drags and live window resizes, widths are persisted on every
mouse-move tick:

- `SlideoutController.contentWidth`/`slideoutWidth` setters call `onContentResize`/
  `onSlideoutResize` (`Maccy/Observables/SlideoutController.swift:81-95`), which write
  `Defaults[.windowSize]` / `Defaults[.previewWidth]`
  (`Maccy/Observables/AppState.swift:44-50`).
- `FloatingPanel.windowWillResize` additionally calls `saveWindowFrame` per event
  (`Maccy/FloatingPanel.swift:222-227`), which writes `Defaults[.windowSize]` and
  `Defaults[.windowPosition]`.

Each write serializes through UserDefaults and wakes any `Defaults.updates` observers.

**Fix.**

1. Split "current width" (in-memory, observable) from "persisted width". The setters keep
   updating in-memory state; persistence moves to the existing end-of-gesture hooks:
   `SlideoutController.endResize()`, `DragGesture.onEnded` in `SlideoutView`, and
   `windowDidEndLiveResize` in `FloatingPanel`.
2. Remove the `saveWindowFrame` call from `windowWillResize` (it already runs in
   `windowDidEndLiveResize` via `endResize`; if not, add it there).
3. Verify nothing observes `.windowSize`/`.previewWidth` live (current grep: nothing does —
   only read at open time), so deferring writes is safe even if the app crashes mid-drag
   (worst case: last-committed size is restored).

**Files.**
- `Maccy/Observables/SlideoutController.swift`
- `Maccy/Observables/AppState.swift`
- `Maccy/FloatingPanel.swift`
- `Maccy/Views/SlideoutView.swift`

**Acceptance.** Dragging the divider tracks the cursor without hitching; `defaults read`
shows sizes persisted after the drag ends.

---

## Verification plan (applies to all phases)

1. **Unit tests.** `MaccyTests` currently covers `SlideoutController` clamping via
   `ColorImageTests.swift` additions from #34/#36 — add tests for:
   - `isMultiSelectInProgress` stored-flag transitions (phase 2).
   - Decorator caching: `previewText`/`hasImage` stable across repeated access and correct
     for text/RTF/image fixtures (phase 1).
2. **Performance harness.** Extend `MaccyTests/PerformanceBaselineTests.swift`
   (see `docs/performance-baseline.md`) with two new operations:
   - `Navigation.keypressProxy` — measure N sequential `navigator.highlightNext()` calls
     against a rendered `NSHostingView` list proxy.
   - `Preview.renderProxy` — measure `PreviewItemView` body evaluation for long-text, RTF,
     and image fixtures.
   Record before/after CSV rows in this doc, same as the issue #8 comparison run.
3. **Instruments.** SwiftUI template on the real app: verify view-body counts per keypress
   (phase 2 acceptance) and absence of decode/parse frames on the main thread (phases 1, 3).
4. **Manual smoke.** Sidebar mode + fill height + preview auto-open on: open via shortcut,
   hold ↓ through 200 mixed items (text, huge text, RTF, screenshots), drag both dividers,
   toggle preview with the shortcut, multi-select with ⌘-click, delete items, pin/unpin.

## Suggested sequencing

| PR | Content | Risk |
|----|---------|------|
| 1 | Phase 1 + Phase 2 (caching + stored multi-select flag) | Low — pure memoization; watch duplicate-merge path |
| 2 | Phase 3 (off-main-actor downsampling) | Medium — concurrency; keep task coalescing/cancellation |
| 3 | Phase 4 + Phase 5a (debounce + previewDelay default/migration) | Low |
| 4 | Phase 5b (open path) | Medium — window/animation edge cases across display modes |
| 5 | Phase 6 (persistence throttling) | Low |

Each PR should include the harness numbers for the operations it affects.
