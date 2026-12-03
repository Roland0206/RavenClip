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
  func testStorageSettingsOpenWithoutChangingCaptureTypes() {
    let previous = Defaults[.enabledPasteboardTypes]
    defer { Defaults[.enabledPasteboardTypes] = previous }
    let partialTypes: Set<NSPasteboard.PasteboardType> = [.string, .png]
    Defaults[.enabledPasteboardTypes] = partialTypes
    let host = NSHostingView(rootView: StorageSettingsPane())
    host.frame = .init(x: 0, y: 0, width: 510, height: 680)
    host.layoutSubtreeIfNeeded()
    _ = host.fittingSize
    XCTAssertEqual(Defaults[.enabledPasteboardTypes], partialTypes)
  }

  func testShortcutsRequireMappableSingleCharacter() {
    XCTAssertTrue(KeyShortcut.create(character: "").isEmpty)
    XCTAssertTrue(KeyShortcut.create(character: "ab").isEmpty)
    XCTAssertTrue(KeyShortcut.create(character: "🦅").isEmpty)
    XCTAssertEqual(KeyShortcut.create(character: "1").count, 3)
  }

  func testSettingsLayoutProbe() throws {
    let enabled = ProcessInfo.processInfo.environment["RAVENCLIP_SETTINGS_PROBE"] == "1"
    try XCTSkipUnless(TestingEnvironment.isEnabled && enabled, "Opt-in offscreen settings layout measurement")
    let panes: [(String, () -> AnyView)] = [
      ("General", { AnyView(GeneralSettingsPane()) }),
      ("Appearance", { AnyView(AppearanceSettingsPane()) }),
      ("Storage", { AnyView(StorageSettingsPane()) })
    ]
    for (name, makePane) in panes {
      var samples: [TimeInterval] = []
      for _ in 0..<10 {
        let start = ProcessInfo.processInfo.systemUptime
        let host = NSHostingView(rootView: makePane())
        host.frame = .init(x: 0, y: 0, width: 710, height: 680)
        host.layoutSubtreeIfNeeded()
        _ = host.fittingSize
        samples.append((ProcessInfo.processInfo.systemUptime - start) * 1_000)
      }
      let sorted = samples.dropFirst().sorted()
      print("SETTINGS_PROBE \(name) first=\(samples[0])ms warm_median=\(sorted[sorted.count / 2])ms")
    }
  }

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
        var lastBitmap: NSBitmapImageRep?
        for _ in 0..<12 {
          try await Task.sleep(for: .milliseconds(30))
          view.layoutSubtreeIfNeeded()
          view.displayIfNeeded()
          let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
          view.cacheDisplay(in: view.bounds, to: bitmap)
          lastBitmap = bitmap
          guard try drawsSurface(in: bitmap, colors: surfaces) else { continue }
          matched = true
          break
        }
        if let png = lastBitmap?.representation(using: .png, properties: [:]) {
          let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
          attachment.name = "\(label)-\(theme.rawValue)-\(mode.rawValue)"
          attachment.lifetime = .keepAlways
          add(attachment)
        }
        XCTAssertTrue(matched, "\(label) did not draw \(theme.rawValue) \(mode.rawValue) surfaces")
      }
    }
  }

  private func drawsSurface(in bitmap: NSBitmapImageRep, colors: [NSColor]) throws -> Bool {
    // colorAt returns calibrated RGB even for ICC-tagged sRGB captures. Convert the image, not those tagged pixels.
    let image = try XCTUnwrap(bitmap.cgImage)
    let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try XCTUnwrap(CGContext(
      data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
      space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
    var samples = 0, hits = 0
    for y in stride(from: 4, to: image.height, by: 24) {
      for x in stride(from: 4, to: image.width, by: 24) {
        samples += 1
        let offset = y * context.bytesPerRow + x * 4
        guard pixels[offset + 3] == 255 else { continue }
        if colors.contains(where: { color in
          max(abs(Double(pixels[offset]) - color.redComponent * 255),
              abs(Double(pixels[offset + 1]) - color.greenComponent * 255),
              abs(Double(pixels[offset + 2]) - color.blueComponent * 255)) <= 3
        }) { hits += 1 }
      }
    }
    return hits > samples / 12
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
