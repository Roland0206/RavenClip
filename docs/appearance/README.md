# RavenVoice × Maccy appearance comparison

![Offscreen RavenVoice result and editor beside Maccy search and selection: Raven in light, dark and both Increased Contrast modes, plus Fjord, Paper, Brown Plum and Ghost Type Charcoal. Maccy Native controls appear below standard Raven in light and dark.](ravenvoice-maccy-comparison.png)

This is an **offscreen design render**, not a screenshot. All text is synthetic. Neither app is launched, no window is created, and no mic, clipboard, history store, or desktop is accessed. “Copied to clipboard” is a fixture label, not an action.

| Panel | Production sources and fixture limits |
| --- | --- |
| RavenVoice result | Production `RavenMacTheme` and `StatusSurface` with synthetic success content and reconstructed hover controls. The normal result is opaque. Glass can apply to compact status on macOS 26+ with Reduce Transparency off; that state is not pictured. No overlay or child window runs. |
| RavenVoice editor | Unmodified `OverlayTranscriptEditor` from `OverlayActions.swift`, with an opaque surface and native Cancel/Save buttons. Result and editor are shown together for comparison, not as a live workflow. |
| Maccy search and selected row | Production `RavenAppearancePalette` and `SearchFieldView`. Popup and history rows reconstruct `ContentView` and `ListItemView` styling over synthetic items. The search focus cue is requested, but no control is made first responder. Native uses its regular search controls on a solid stand-in, not live Glass or Vibrancy. |

Raven, Fjord, and Paper adapt to Light/Dark; Brown Plum and Ghost Type Charcoal are fixed dark, shown here on a simulated light system. Native remains Maccy’s default. App preferences are independent. Standard themed Maccy uses a softened frame and quieter selection tint, a 1 pt focused search outline, and no selection rail. Increased Contrast strengthens the focus outline to 3 pt and adds a 3 pt selection rail. The two apps share preset colors, not identical surfaces or selection styles.

## Maccy settings in real hosted views

[Appearance pane: Fjord Light](settings-fjord-light.png) · [Appearance pane: Paper Dark](settings-paper-dark.png)

These are offscreen captures of the production SwiftUI pane in an AppKit window, not the comparison fixture. `ThemeWindowTests.testHostedScreensRenderSelectedLightAndDarkPalettes` switches the same open popup, Archive, and Settings views between both choices and attaches all six captures to the test result. It uses isolated preferences and history; no production desktop capture.

## Contrast checks

The generator prints WCAG relative-luminance ratios for the token pairs it renders, not antialiased pixel values. It requires at least 4.5:1 for Maccy’s selected row text and search text (including muted text), and 3:1 for its focused search outline and Increased Contrast selection rail. It verifies there is no standard selection rail. Decorative frame edges and exact cross-app color matches are not checked. RavenVoice result title, result hint, and editor body text are reported against the opaque `panelBackground`; these checks do not establish overall accessibility compliance.

## Regenerate

Run with a macOS Swift toolchain. Pass a Maccy checkout with the preset implementation and production search view. The script compiles a standalone helper in a temporary directory, reads RavenVoice source and theme resources without modifying them, and prints contrast checks and source fingerprints. Neither app is built or launched.

```sh
./docs/appearance/render-comparison.sh /Users/roland/Packages/ravenvoice .
# Optional third argument: PNG path (default: docs/appearance/ravenvoice-maccy-comparison.png)
```

Generated on macOS 27.2.1 with Swift 6.4.2. Fingerprints cover source contents, including working-tree changes; fonts and SF Symbols may vary across macOS versions.

| Inputs | SHA-256 source fingerprint |
| --- | --- |
| RavenVoice working tree at `50fc10a` | `102f89967a07833f5fe6f4d15d2be6504e3893e10d6407d68a9755a751a889fb` |
| Integrated Maccy sources based on `e6c37e5` | `eec62ed2af2b5dd57cf9fcbb586b744414329382e3df522fc16997fec8bae4b6` |
