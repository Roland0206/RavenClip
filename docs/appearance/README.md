# RavenVoice × Maccy appearance comparison

![Offscreen comparison of RavenVoice’s result and editor beside Maccy’s search and selected row, in light, dark, and both Increased Contrast appearances.](ravenvoice-maccy-comparison.png)

This is a **design render**, not a screenshot. All text is synthetic. Neither app is launched, no window is created, and no mic, clipboard, history store, or desktop is accessed. “Copied to clipboard” is a fixture label, not an action.

| Panel | Production sources | What the sheet approximates |
| --- | --- | --- |
| RavenVoice result | Production `RavenMacTheme` resolving `raven-light.json` and `raven.json`; labels, symbols, and styling from `TransientStatusOverlayController.swift` and `OverlayActions.swift` | Rebuilt success panel and visible hover controls, composited without the live result material or child window. |
| RavenVoice editor | Unmodified `OverlayTranscriptEditor` from `OverlayActions.swift` with its opaque panel surface and native Cancel/Save buttons | Native AppKit view in isolation. Result and editor appear together here for comparison, not as a real workflow. |
| Maccy search and selected row | Opt-in `RavenAppearancePalette` from `Maccy/Views/ContentView.swift` and unmodified `Maccy/Views/SearchFieldView.swift` in `NSHostingView` | Search focus outline is requested without making a real control first responder. Popup and history rows reconstruct `ContentView` and `ListItemView` styling over synthetic items; no live navigation, preview, or shortcut handling. |

For this comparison, choose **Raven** in RavenVoice and set **Raven appearance** to **System**. RavenVoice also offers fixed Light/Dark choices; Maccy’s optional Raven preset follows the system and does not read RavenVoice settings. Native appearance changes under Increased Contrast, but the JSON palette does not. Maccy’s **Use Raven appearance** option uses stronger edge and accent colors, thicker outlines, and a wider rail under Increased Contrast. Default Maccy appearance is not pictured.

Maccy’s standard surface, field, edge, text, accent, and selection mirror RavenVoice’s `windowBackground`, `fieldBackground`, `windowBorder`, `bodyText`, `accent`, and `selectionBackground`, respectively. Both use `#593C91` accents on light and `#C6B9FF` on dark. RavenVoice’s result uses its separate panel surface, so it need not match Maccy’s popup background. Preserve shared standard roles and Maccy’s stronger contrast cues; recheck the pairs below if either preset changes.

## Contrast checks

Ratios use WCAG relative luminance. Maccy values are source token pairs, not antialiased pixel values. The generator checks the six shared standard color roles against the current RavenVoice assets in light and dark. It also checks at least 4.5:1 for selected text and 3:1 for the focused outline, popup outline, and rail against their listed surfaces.

| Appearance | Selected text / row | Focus outline / field | Popup outline / surface | Rail / row |
| --- | ---: | ---: | ---: | ---: |
| Light | 11.17:1 | 8.17:1 | 4.86:1 | 5.64:1 |
| Dark | 8.87:1 | 8.98:1 | 4.19:1 | 5.73:1 |
| Light · Increased Contrast | 12.83:1 | 12.41:1 | 8.73:1 | 8.56:1 |
| Dark · Increased Contrast | 10.22:1 | 11.58:1 | 10.10:1 | 7.40:1 |

RavenVoice’s opaque token pairs (result title, result hint, editor text) give **14.94:1 / 8.33:1 / 14.94:1** in light and **13.48:1 / 8.96:1 / 13.48:1** in dark. The editor uses `panelBackground`, not `editorBackground`. Comparing the editor title token with a sampled background pixel gives **14.94:1** in light and **13.48:1** in dark in this offscreen fixture, unchanged under Increased Contrast. Live material and backgrounds may differ. These checks cover named pairs, not overall accessibility compliance.

## Regenerate

Run from the Maccy repo with a macOS Swift toolchain. The second argument must point to a Maccy checkout containing the Raven appearance implementation. The script compiles a standalone helper to a temporary directory, reads RavenVoice source and theme resources without modifying them, and prints the contrast checks. Neither app is built or launched.

```sh
./docs/appearance/render-comparison.sh /Users/roland/Packages/ravenvoice .
# Optional third argument: output PNG path (default: docs/appearance/ravenvoice-maccy-comparison.png)
```

Generated on macOS 27.2.1 with Swift 6.4.2. Source fingerprints include uncommitted changes and are printed by the generator:

| Working tree | SHA-256 source fingerprint |
| --- | --- |
| RavenVoice at `50fc10a` | `3fd41380b56e839be391a3c5100ecaf7121e5bbb0f68bb43c2bb11cd88ff6470` |
| Maccy at `d11e4a4` | `cb5f937bdcc6f7865955cfc29ef26f1c3267b2691743b043ec63e5484578f970` |

Fonts, SF Symbols, and native material can vary across macOS versions.
