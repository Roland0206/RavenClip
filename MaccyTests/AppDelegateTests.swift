import XCTest
import AppKit
import Defaults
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
