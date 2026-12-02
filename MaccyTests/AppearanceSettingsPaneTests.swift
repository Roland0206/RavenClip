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

  func testRavenAppearanceDefaultsToNative() {
    XCTAssertFalse(Defaults.Keys.useRavenAppearance.defaultValue)
  }

  func testRavenSearchOutlineDistinguishesFocusWithoutColor() {
    let standard = RavenAppearancePalette(colorScheme: .light, contrast: .standard)
    let increased = RavenAppearancePalette(colorScheme: .light, contrast: .increased)

    XCTAssertGreaterThan(standard.searchOutlineWidth(isFocused: true), standard.searchOutlineWidth(isFocused: false))
    XCTAssertGreaterThan(increased.searchOutlineWidth(isFocused: true), increased.searchOutlineWidth(isFocused: false))
    XCTAssertGreaterThan(increased.searchOutlineWidth(isFocused: true), standard.searchOutlineWidth(isFocused: true))
    XCTAssertGreaterThan(increased.selectionRailWidth, standard.selectionRailWidth)
  }

  func testRavenSelectionAndSearchChromeMeetContrastThresholds() throws {
    for scheme in [ColorScheme.light, .dark] {
      for contrast in [ColorSchemeContrast.standard, .increased] {
        let palette = RavenAppearancePalette(colorScheme: scheme, contrast: contrast)
        XCTAssertGreaterThanOrEqual(try contrastRatio(palette.text, palette.selection), 4.5)
        XCTAssertGreaterThanOrEqual(try contrastRatio(palette.text, palette.field), 4.5)
        XCTAssertGreaterThanOrEqual(try contrastRatio(palette.accent, palette.selection), 3)
        XCTAssertGreaterThanOrEqual(try contrastRatio(palette.accent, palette.field), 3)
        XCTAssertGreaterThanOrEqual(try contrastRatio(palette.edge, palette.field), 3)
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
