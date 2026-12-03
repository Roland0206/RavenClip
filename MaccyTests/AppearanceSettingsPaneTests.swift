import AppKit
import Defaults
import SwiftUI
import XCTest
@testable import Maccy

@MainActor
final class AppearanceSettingsPaneTests: XCTestCase {
  func testShortEnglishWarningKeepsSingleLineHeight() throws {
    let size = warningSize(localeIdentifier: "en")

    XCTAssertGreaterThan(size.width, 0)
    XCTAssertLessThanOrEqual(size.width, 430)
    XCTAssertLessThanOrEqual(size.height, 18)
  }

  func testLongFrenchWarningWrapsAndKeepsFullHeight() throws {
    let englishSize = warningSize(localeIdentifier: "en")
    let frenchSize = warningSize(localeIdentifier: "fr")

    XCTAssertLessThanOrEqual(frenchSize.width, 430)
    XCTAssertGreaterThan(frenchSize.height, englishSize.height)
  }

  func testWarningVisibilityRemainsTiedToFooterState() {
    XCTAssertEqual(OpenPreferencesWarningView(showFooter: true).warningOpacity, 0)
    XCTAssertEqual(OpenPreferencesWarningView(showFooter: false).warningOpacity, 1)
  }

  func testMaccyThemeCurrentFallsBackToLegacyUntilExplicitlySelected() {
    let previousTheme = Defaults[.maccyTheme]
    let previousLegacySwitch = Defaults[.useRavenAppearance]
    defer {
      Defaults[.maccyTheme] = previousTheme
      Defaults[.useRavenAppearance] = previousLegacySwitch
    }

    XCTAssertFalse(Defaults.Keys.useRavenAppearance.defaultValue)
    XCTAssertNil(Defaults.Keys.maccyTheme.defaultValue)
    Defaults.reset(.maccyTheme)
    Defaults.reset(.useRavenAppearance)
    XCTAssertEqual(MaccyTheme.current, .native)
    Defaults[.useRavenAppearance] = true
    XCTAssertEqual(MaccyTheme.current, .raven)
    XCTAssertNil(Defaults[.maccyTheme])

    MaccyTheme.current = .native
    XCTAssertEqual(Defaults[.maccyTheme], .native)
    XCTAssertEqual(MaccyTheme.current, .native)
    MaccyTheme.current = .fjord
    Defaults[.useRavenAppearance] = false
    XCTAssertEqual(Defaults[.maccyTheme], .fjord)
    XCTAssertEqual(MaccyTheme.current, .fjord)
  }

  func testMaccyThemeEffectiveModePreservesPreferenceForAdaptiveThemes() {
    let previousMode = Defaults[.maccyAppearanceMode]
    defer { Defaults[.maccyAppearanceMode] = previousMode }

    XCTAssertEqual(Defaults.Keys.maccyAppearanceMode.defaultValue, .system)
    XCTAssertEqual(MaccyTheme.allCases.filter(\.supportsAppearance), [.native, .raven, .fjord, .paper])
    for mode in MaccyAppearanceMode.allCases {
      Defaults[.maccyAppearanceMode] = mode
      for theme in MaccyTheme.allCases {
        XCTAssertEqual(theme.effectiveMode(Defaults[.maccyAppearanceMode]), theme.supportsAppearance ? mode : .dark)
      }
      XCTAssertEqual(Defaults[.maccyAppearanceMode], mode)
    }
  }

  func testRavenAppearancePaletteMatchesPresetSurfaces() throws {
    let variants: [(MaccyTheme, ColorScheme, UInt32)] = [
      (.raven, .light, 0xF8F6FD), (.raven, .dark, 0x171923),
      (.fjord, .light, 0xF1F7F7), (.fjord, .dark, 0x122126),
      (.paper, .light, 0xFBF7EF), (.paper, .dark, 0x241F1A),
      (.ghostTypeCharcoal, .light, 0x2B2F37), (.ghostTypeCharcoal, .dark, 0x2B2F37),
      (.brownPlum, .light, 0x2C2327), (.brownPlum, .dark, 0x2C2327),
    ]
    for (theme, scheme, expectedSurface) in variants {
      let palette = RavenAppearancePalette(theme: theme, colorScheme: scheme, contrast: .standard)
      let rgb = try XCTUnwrap(NSColor(palette.surface).usingColorSpace(.sRGB))
      let channels = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent]
      let actualSurface = channels.reduce(UInt32.zero) { ($0 << 8) | UInt32(($1 * 255).rounded()) }
      XCTAssertEqual(actualSurface, expectedSurface, "\(theme) \(scheme)")
    }
  }

  func testRavenSearchOutlineDistinguishesFocusWithoutColor() {
    let standard = RavenAppearancePalette(colorScheme: .light, contrast: .standard)
    let increased = RavenAppearancePalette(colorScheme: .light, contrast: .increased)

    XCTAssertEqual(standard.searchOutlineWidth(isFocused: false), 0.5)
    XCTAssertEqual(standard.searchOutlineWidth(isFocused: true), 1)
    XCTAssertEqual(increased.searchOutlineWidth(isFocused: false), 2)
    XCTAssertEqual(increased.searchOutlineWidth(isFocused: true), 3)
    XCTAssertEqual(standard.selectionRailWidth, 0)
    XCTAssertEqual(increased.selectionRailWidth, 3)
    XCTAssertNotEqual(standard.selection, increased.selection)
  }

  func testRavenAppearancePaletteSelectionAndSearchMeetContrastThresholds() throws {
    for theme in MaccyTheme.allCases where theme != .native {
      for scheme in [ColorScheme.light, .dark] {
        for contrast in [ColorSchemeContrast.standard, .increased] {
          let palette = RavenAppearancePalette(theme: theme, colorScheme: scheme, contrast: contrast)
          let variant = "\(theme) \(scheme) \(contrast)"
          XCTAssertGreaterThanOrEqual(try contrastRatio(palette.text, palette.selection), 4.5, variant)
          XCTAssertGreaterThanOrEqual(try contrastRatio(palette.text, palette.field), 4.5, variant)
          XCTAssertGreaterThanOrEqual(try contrastRatio(palette.mutedText, palette.section), 4.5, variant)
          XCTAssertGreaterThanOrEqual(
            try contrastRatio(palette.searchOutlineColor(isFocused: true), palette.field), 3, variant
          )
          if contrast == .increased {
            XCTAssertGreaterThanOrEqual(try contrastRatio(palette.accent, palette.selection), 3, variant)
            XCTAssertGreaterThanOrEqual(
              try contrastRatio(palette.searchOutlineColor(isFocused: false), palette.field), 3, variant
            )
          }
        }
      }
    }
  }

  private func contrastRatio(_ foreground: Color, _ background: Color) throws -> CGFloat {
    func luminance(_ color: Color) throws -> CGFloat {
      let rgb = try XCTUnwrap(NSColor(color).usingColorSpace(.sRGB))
      func linear(_ channel: CGFloat) -> CGFloat {
        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
      }
      return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
    }

    let foregroundLuminance = try luminance(foreground)
    let backgroundLuminance = try luminance(background)
    return (max(foregroundLuminance, backgroundLuminance) + 0.05) /
      (min(foregroundLuminance, backgroundLuminance) + 0.05)
  }

  private func warningSize(localeIdentifier: String) -> CGSize {
    let text = localizedWarning(localeIdentifier: localeIdentifier)
    let recorder = SizeRecorder()
    let warning = OpenPreferencesWarningView(
      showFooter: false,
      text: LocalizedStringKey(text)
    )
    .background(GeometryReader { proxy in
      Color.clear.onAppear {
        recorder.size = proxy.size
      }
    })
    let root = VStack(spacing: 0) {
      warning
      Color.clear.frame(height: 100)
    }
    .frame(width: 430)
    let host = NSHostingView(rootView: root)
    host.frame = NSRect(x: 0, y: 0, width: 430, height: 114)
    host.layoutSubtreeIfNeeded()
    RunLoop.current.run(until: .now.addingTimeInterval(0.05))
    host.layoutSubtreeIfNeeded()
    return recorder.size
  }

  private func localizedWarning(localeIdentifier: String) -> String {
    let appBundle = Bundle(for: AppDelegate.self)
    guard
      let resourcePath = appBundle.path(forResource: localeIdentifier, ofType: "lproj"),
      let localizedBundle = Bundle(path: resourcePath)
    else {
      XCTFail("Missing \(localeIdentifier) localization")
      return ""
    }

    return localizedBundle.localizedString(
      forKey: "OpenPreferencesWarning",
      value: nil,
      table: "AppearanceSettings"
    )
  }
}

private final class SizeRecorder {
  var size = CGSize.zero
}
