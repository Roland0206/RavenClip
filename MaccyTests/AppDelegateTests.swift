import XCTest
import AppKit
import Defaults
import SwiftUI
@testable import Maccy

class CollectionSurroundingTests: XCTestCase {
  let items = ["pin1", "pin2", "recent1", "recent2", "recent3"]

  func testNearest() {
    XCTAssertEqual(items.nearest(to: "recent1") { $0 != "recent1" }, "recent2")
    XCTAssertEqual(items.nearest(to: "recent2") { $0 != "recent2" }, "recent3")
    XCTAssertEqual(items.nearest(to: "recent3") { $0 != "recent3" }, "recent2")
    XCTAssertNil(items.nearest(to: "recent1") { _ in false })
    XCTAssertNil(items.nearest(to: "missing") { _ in true })
  }

  func testNearestWithMultipleLeadingMatchesExcluded() {
    let excluded: Set<String> = ["a", "b", "recent1"]
    let items = ["a", "b", "recent1", "recent2", "recent3"]
    XCTAssertEqual(items.nearest(to: "recent1") { !excluded.contains($0) }, "recent2")
  }
}

@MainActor
class AppDelegateMigrationTests: XCTestCase {
  private let savedEnabledPasteboardTypes = Defaults[.enabledPasteboardTypes]
  private let savedMigrations = Defaults[.migrations]

  override func setUp() {
    super.setUp()
    Defaults[.migrations] = [
      "2024-07-01-version-2": true,
      "2026-07-12-preview-delay-200": true
    ]
  }

  override func tearDown() {
    Defaults[.enabledPasteboardTypes] = savedEnabledPasteboardTypes
    Defaults[.migrations] = savedMigrations
    super.tearDown()
  }

  func testMigrationAddsJPEGAndHEICToEnabledImageCapture() {
    Defaults[.enabledPasteboardTypes] = [.png, .string, .tiff]

    AppDelegate().migrateUserDefaults()

    XCTAssertEqual(
      Defaults[.enabledPasteboardTypes],
      Set([.heic, .jpeg, .png, .string, .tiff])
    )
    XCTAssertEqual(Defaults[.migrations][AppDelegate.jpegHeicCaptureMigrationKey], true)
  }

  func testMigrationCompletesPartiallyEnabledImageCapture() {
    Defaults[.enabledPasteboardTypes] = [.jpeg, .png, .string, .tiff]

    AppDelegate().migrateUserDefaults()

    XCTAssertEqual(
      Defaults[.enabledPasteboardTypes],
      Set([.heic, .jpeg, .png, .string, .tiff])
    )
  }

  func testMigrationPreservesDisabledImageCapture() {
    Defaults[.enabledPasteboardTypes] = [.html, .rtf, .string]

    AppDelegate().migrateUserDefaults()

    XCTAssertEqual(Defaults[.enabledPasteboardTypes], Set([.html, .rtf, .string]))
    XCTAssertEqual(Defaults[.migrations][AppDelegate.jpegHeicCaptureMigrationKey], true)
  }

  func testMigrationDoesNotReenableImagesWhenRepeated() {
    let delegate = AppDelegate()
    Defaults[.enabledPasteboardTypes] = [.png, .string, .tiff]
    delegate.migrateUserDefaults()
    Defaults[.enabledPasteboardTypes].subtract(StorageType.images.types)

    delegate.migrateUserDefaults()

    XCTAssertEqual(Defaults[.enabledPasteboardTypes], Set([.string]))
    XCTAssertEqual(Defaults[.migrations][AppDelegate.jpegHeicCaptureMigrationKey], true)
  }

  func testDefaultInstallIncludesJPEGAndHEICWithoutMigrationChanges() {
    Defaults.reset(.enabledPasteboardTypes)
    let defaultTypes = Defaults[.enabledPasteboardTypes]

    AppDelegate().migrateUserDefaults()

    XCTAssertEqual(defaultTypes, Set(StorageType.all.types))
    XCTAssertTrue(defaultTypes.isSuperset(of: [.jpeg, .heic]))
    XCTAssertEqual(Defaults[.enabledPasteboardTypes], defaultTypes)
  }
}

@MainActor
final class ThemeWindowTests: XCTestCase {
  func testNamedAppearancesPreserveSystemAndAccessibility() {
    for theme in MaccyTheme.allCases {
      let adaptive = theme.supportsAppearance
      XCTAssertEqual(ThemeWindows.name(theme: theme, mode: .system, highContrast: false), adaptive ? nil : .darkAqua)
      XCTAssertEqual(ThemeWindows.name(theme: theme, mode: .light, highContrast: true),
                     adaptive ? .accessibilityHighContrastAqua : .accessibilityHighContrastDarkAqua)
      XCTAssertEqual(ThemeWindows.name(theme: theme, mode: .dark, highContrast: true), .accessibilityHighContrastDarkAqua)
    }
  }

  #if DEBUG
  func testHostedScreensRenderSelectedLightAndDarkPalettes() async throws {
    try XCTSkipUnless(TestingEnvironment.isEnabled, "Requires isolated preferences, pasteboard and archive")
    let savedTheme = Defaults[.maccyTheme], savedMode = Defaults[.maccyAppearanceMode]
    defer { Defaults[.maccyTheme] = savedTheme; Defaults[.maccyAppearanceMode] = savedMode }
    let settings = NSWindow(contentViewController: NSHostingController(rootView: AppearanceSettingsPane()))
    let archive = NSWindow(contentViewController: NSHostingController(rootView: ArchiveModeView(viewModel: .init(store: nil))))
    let popup = NSPanel(contentViewController: NSHostingController(rootView: ContentView()))
    let screens: [(String, NSWindow, NSSize)] = [("Settings", settings, .init(width: 710, height: 680)),
                                               ("Archive", archive, .init(width: 900, height: 560)),
                                               ("Popup", popup, .init(width: 430, height: 300))]
    for (_, window, size) in screens {
      window.setContentSize(size)
      ThemeWindows.shared.track(window)
    }
    for (theme, mode) in [(MaccyTheme.fjord, MaccyAppearanceMode.light), (.paper, .dark)] {
      MaccyTheme.current = theme
      Defaults[.maccyAppearanceMode] = mode
      let palette = RavenAppearancePalette(theme: theme, colorScheme: mode == .light ? .light : .dark, contrast: .standard)
      let surfaces = [palette.surface, palette.field, palette.section].compactMap { NSColor($0).usingColorSpace(.sRGB) }
      for (label, window, _) in screens {
        let view = try XCTUnwrap(window.contentView)
        var matched = false
        for _ in 0..<12 {
          try await Task.sleep(for: .milliseconds(30))
          view.layoutSubtreeIfNeeded()
          view.displayIfNeeded()
          let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
          view.cacheDisplay(in: view.bounds, to: bitmap)
          // Sample across the whole view, not one layout-dependent coordinate.
          var samples = 0, hits = 0
          for x in stride(from: 4, to: bitmap.pixelsWide, by: 24) {
            for y in stride(from: 4, to: bitmap.pixelsHigh, by: 24) {
              samples += 1
              guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), pixel.alphaComponent > 0.9 else { continue }
              if surfaces.contains(where: { max(abs(pixel.redComponent - $0.redComponent), abs(pixel.greenComponent - $0.greenComponent),
                                                abs(pixel.blueComponent - $0.blueComponent)) < 0.012 }) { hits += 1 }
            }
          }
          guard hits > samples / 12 else { continue }
          matched = true
          let attachment = XCTAttachment(data: try XCTUnwrap(bitmap.representation(using: .png, properties: [:])), uniformTypeIdentifier: "public.png")
          attachment.name = "\(label)-\(theme.rawValue)-\(mode.rawValue)"
          attachment.lifetime = .keepAlways
          add(attachment)
          break
        }
        XCTAssertTrue(matched, "\(label) did not draw \(theme.rawValue) \(mode.rawValue) surfaces")
      }
    }
  }
  #endif

  func testOpenWindowsSwitchTogetherWithoutOverridingOtherWindows() async throws {
    let savedTheme = Defaults[.maccyTheme], savedMode = Defaults[.maccyAppearanceMode]
    defer { Defaults[.maccyTheme] = savedTheme; Defaults[.maccyAppearanceMode] = savedMode }
    let settings = NSWindow(contentViewController: NSHostingController(rootView: AppearanceSettingsPane()))
    let archive = NSWindow(contentViewController: NSHostingController(rootView: ArchiveModeView(viewModel: .init(store: nil))))
    let unrelated = NSPanel()
    MaccyTheme.current = .native
    Defaults[.maccyAppearanceMode] = .system
    for window in [settings, archive] { ThemeWindows.shared.track(window); XCTAssertNil(window.appearance) }
    let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    for (theme, mode) in [(MaccyTheme.paper, MaccyAppearanceMode.light), (.ghostTypeCharcoal, .light), (.native, .dark), (.native, .system)] {
      MaccyTheme.current = theme
      Defaults[.maccyAppearanceMode] = mode
      let expected = ThemeWindows.name(theme: theme, mode: mode, highContrast: highContrast)
      for _ in 0..<100 where settings.appearance?.name != expected || archive.appearance?.name != expected {
        try await Task.sleep(for: .milliseconds(10))
      }
      XCTAssertEqual(settings.appearance?.name, expected)
      XCTAssertEqual(archive.appearance?.name, expected)
      XCTAssertNil(unrelated.appearance)
    }
  }
}

@MainActor
class AppDelegateTerminationTests: XCTestCase {
  let savedClearOnQuit = Defaults[.clearOnQuit]

  override func tearDown() {
    Defaults[.clearOnQuit] = savedClearOnQuit
    super.tearDown()
  }

  func testClearOnQuitClearsHistoryOnNormalQuit() {
    Defaults[.clearOnQuit] = true
    let delegate = AppDelegate()

    XCTAssertTrue(delegate.shouldClearHistoryOnTerminate)
  }

  func testClearOnQuitDoesNotClearHistoryDuringSystemPowerOff() {
    Defaults[.clearOnQuit] = true
    let delegate = AppDelegate()

    delegate.workspaceWillPowerOff(Notification(name: NSWorkspace.willPowerOffNotification))

    XCTAssertFalse(delegate.shouldClearHistoryOnTerminate)
  }
}
