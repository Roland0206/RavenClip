import XCTest
import AppKit
import Defaults
@testable import Maccy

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
