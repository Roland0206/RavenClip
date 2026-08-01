import AppKit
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
