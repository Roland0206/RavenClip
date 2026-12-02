import AppKit
import Darwin
import SwiftUI
import XCTest
@testable import Maccy

final class ScreenshotShelfTests: XCTestCase {
  private let start = Date(timeIntervalSince1970: 1_700_000_000)
  private let image = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aBrsAAAAASUVORK5CYII=")!

  func testScanRequiresCaptureMetadataAndWaitsForItWithoutImportingOldOrNestedFiles() throws {
    try withFolder { folder in
      let capture = try makeImage(in: folder, named: "untitled.png", at: start + 1)
      let ordinary = try makeImage(in: folder, named: "Screenshot 123.png", at: start + 1)
      try tag(ordinary, isCapture: false)
      let old = try makeImage(in: folder, named: "old.png", at: start - 1)
      try tag(old)
      let nested = folder.appendingPathComponent("nested")
      try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
      try tag(makeImage(in: nested, named: "nested.png", at: start + 1))
      let link = folder.appendingPathComponent("link.png")
      try FileManager.default.createSymbolicLink(at: link, withDestinationURL: capture)
      let identity = try ScreenshotShelfFiles.directoryIdentity(folder)

      let firstScan = try ScreenshotShelfFiles.scan(folder, identity: identity, after: start, now: start + 2)
      XCTAssertTrue(firstScan.confirmed.isEmpty)
      XCTAssertEqual(firstScan.pending.map(\.url.path), [capture.path])
      try tag(capture)
      let files = try ScreenshotShelfFiles.recheck(firstScan.pending, in: folder, identity: identity, now: start + 59)
        .confirmed
      XCTAssertEqual(files.map(\.url.path), [capture.path])
      XCTAssertEqual(files.first.flatMap { ScreenshotShelfFiles.readImage($0, in: folder, identity: identity) }, image)
      XCTAssertTrue(try ScreenshotShelfFiles.scan(folder, identity: identity, after: start, now: start + 61).confirmed.isEmpty)
    }
  }

  func testMovedRemovedAndReplacedPathsCannotBeCopiedOrReappear() throws {
    try withFolder { folder in
      let capture = try makeImage(in: folder, named: "capture.png", at: start + 1)
      try tag(capture)
      let identity = try ScreenshotShelfFiles.directoryIdentity(folder)
      let file = try XCTUnwrap(ScreenshotShelfFiles.scan(folder, identity: identity, after: start, now: start + 2).confirmed.first)
      var entries = ScreenshotShelfEntries()
      let now = ContinuousClock.now
      entries.update([file], wallTime: start + 2, now: now)
      XCTAssertEqual(entries.visible.count, 1)

      let moved = folder.appendingPathComponent("moved.png")
      try FileManager.default.moveItem(at: capture, to: moved)
      XCTAssertNil(ScreenshotShelfFiles.readImage(file, in: folder, identity: identity))
      let movedFiles = try ScreenshotShelfFiles.scan(folder, identity: identity, after: start, now: start + 3)
      entries.update(movedFiles.confirmed, wallTime: start + 3, now: now + .seconds(1))
      XCTAssertTrue(entries.visible.isEmpty)

      try FileManager.default.moveItem(at: moved, to: capture)
      entries.update([file], wallTime: start + 4, now: now + .seconds(2))
      XCTAssertTrue(entries.visible.isEmpty)
      try FileManager.default.removeItem(at: capture)
      XCTAssertNil(ScreenshotShelfFiles.readImage(file, in: folder, identity: identity))
      try tag(makeImage(in: folder, named: "capture.png", at: start + 4))
      XCTAssertNil(ScreenshotShelfFiles.readImage(file, in: folder, identity: identity))
    }
  }

  func testUnavailableFolderFailsWithoutOpeningUnscopedAccess() throws {
    try withFolder { folder in
      let identity = try ScreenshotShelfFiles.directoryIdentity(folder)
      let absent = folder.appendingPathComponent("missing", isDirectory: true)
      XCTAssertThrowsError(try ScreenshotShelfFiles.scan(absent, identity: identity, after: start, now: start))
      XCTAssertThrowsError(try ScreenshotShelfFolderEvents(scopedURL: folder, directory: folder, startAccess: { _ in
        false
      }))
    }
  }

  @MainActor
  func testCopyLatestShortcutUsesDifferentKeyFromDefaultPopup() {
    XCTAssertEqual(ScreenshotShelfView.copyLatestShortcut.key.character, "s")
    XCTAssertEqual(ScreenshotShelfView.copyLatestShortcut.modifiers, [.option, .command])
  }

  func testOversizedScreenshotCannotBeReadForCopy() throws {
    try withFolder { folder in
      let capture = try makeImage(in: folder, named: "large.png", at: start + 1)
      let handle = try FileHandle(forWritingTo: capture)
      defer { try? handle.close() }
      try handle.truncate(atOffset: 64 * 1024 * 1024 + 1)
      try tag(capture)
      let identity = try ScreenshotShelfFiles.directoryIdentity(folder)
      let file = try XCTUnwrap(ScreenshotShelfFiles.scan(folder, identity: identity, after: start, now: start + 2)
        .confirmed.first)
      XCTAssertNil(ScreenshotShelfFiles.readImage(file, in: folder, identity: identity))
    }
  }

  func testExpiryUsesCreationTimeAndDoesNotRenewOnRescan() throws {
    try withFolder { folder in
      let capture = try makeImage(in: folder, named: "capture.png", at: start + 1)
      try tag(capture)
      let identity = try ScreenshotShelfFiles.directoryIdentity(folder)
      let files = try ScreenshotShelfFiles.scan(folder, identity: identity, after: start, now: start + 51).confirmed
      var entries = ScreenshotShelfEntries()
      let now = ContinuousClock.now
      entries.update(files, wallTime: start + 51, now: now)
      entries.update(files, wallTime: start + 52, now: now + .seconds(9))
      XCTAssertEqual(entries.visible.first?.expiresAt, now + .seconds(10))
      entries.expire(at: now + .seconds(9))
      XCTAssertEqual(entries.visible.count, 1)
      entries.expire(at: now + .seconds(10))
      entries.update(files, wallTime: start + 52, now: now + .seconds(10))
      XCTAssertTrue(entries.visible.isEmpty)
      XCTAssertTrue(FileManager.default.fileExists(atPath: capture.path))
    }
  }

  @MainActor
  func testDetectionAndExpiryDoNotTouchPasteboardOrHistoryAndExplicitCopyIsTransient() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let clipboard = Clipboard(pasteboard: board)
    var historyAdds = 0
    clipboard.onNewCopy { _ in historyAdds += 1 }
    let initialChange = board.changeCount
    try withFolder { folder in
      let capture = try makeImage(in: folder, named: "capture.png", at: start + 1)
      try tag(capture)
      let identity = try ScreenshotShelfFiles.directoryIdentity(folder)
      let files = try ScreenshotShelfFiles.scan(folder, identity: identity, after: start, now: start + 51)
      var entries = ScreenshotShelfEntries()
      let now = ContinuousClock.now
      entries.update(files.confirmed, wallTime: start + 51, now: now)
      XCTAssertEqual(entries.visible.count, 1)
      entries.expire(at: now + .seconds(9))
      XCTAssertEqual(entries.visible.count, 1)
      entries.expire(at: now + .seconds(10))
      XCTAssertTrue(entries.visible.isEmpty)
      XCTAssertTrue(FileManager.default.fileExists(atPath: capture.path))
      XCTAssertEqual(board.changeCount, initialChange)
      XCTAssertEqual(historyAdds, 0)

      XCTAssertTrue(clipboard.copyShelfScreenshot(image, type: .png))
      XCTAssertNotEqual(board.changeCount, initialChange)
      XCTAssertEqual(board.pasteboardItems?.count, 1)
      let item = try XCTUnwrap(board.pasteboardItems?.first)
      XCTAssertEqual(item.data(forType: .png), image)
      XCTAssertTrue(item.types.contains(.transient))
      clipboard.checkForChangesInPasteboard()
      XCTAssertEqual(historyAdds, 0)
    }
  }

  private func withFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
  }

  private func makeImage(in directory: URL, named name: String, at creation: Date) throws -> URL {
    let file = directory.appendingPathComponent(name)
    try image.write(to: file)
    try FileManager.default.setAttributes([.creationDate: creation], ofItemAtPath: file.path)
    return file
  }

  private func tag(_ file: URL, isCapture: Bool = true) throws {
    let payload = try PropertyListSerialization.data(fromPropertyList: isCapture, format: .binary, options: 0)
    let result = payload.withUnsafeBytes {
      setxattr(file.path, ScreenshotShelfFiles.captureAttribute, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
    }
    XCTAssertEqual(result, 0)
  }
}
