import AppKit
import XCTest
@testable import Maccy

final class PopupGeometryTests: XCTestCase {
  private let popupSize = NSSize(width: 400, height: 300)
  private let secondaryVisibleFrame = NSRect(x: -1440, y: 30, width: 1440, height: 870)

  func testCursorOriginClampsToSecondaryDisplayBottomLeft() {
    let origin = PopupGeometry.constrainedOrigin(
      NSPoint(x: -1500, y: -50),
      size: popupSize,
      visibleFrame: secondaryVisibleFrame
    )

    XCTAssertEqual(origin, NSPoint(x: -1440, y: 30))
  }

  func testStatusItemOriginClampsToSecondaryDisplayTopRight() {
    let origin = PopupGeometry.constrainedOrigin(
      NSPoint(x: -100, y: 850),
      size: popupSize,
      visibleFrame: secondaryVisibleFrame
    )

    XCTAssertEqual(origin, NSPoint(x: -400, y: 600))
  }

  func testOriginInsideTargetDisplayRemainsUnchanged() {
    let proposedOrigin = NSPoint(x: -1000, y: 300)

    XCTAssertEqual(
      PopupGeometry.constrainedOrigin(
        proposedOrigin,
        size: popupSize,
        visibleFrame: secondaryVisibleFrame
      ),
      proposedOrigin
    )
  }

  func testOversizedPopupAnchorsAtVisibleFrameOrigin() {
    XCTAssertEqual(
      PopupGeometry.constrainedOrigin(
        NSPoint(x: -1200, y: 200),
        size: NSSize(width: 1800, height: 1000),
        visibleFrame: secondaryVisibleFrame
      ),
      secondaryVisibleFrame.origin
    )
  }

  func testMissingScreenKeepsProposedOrigin() {
    let proposedOrigin = NSPoint(x: 120, y: 240)

    XCTAssertEqual(
      PopupGeometry.constrainedOrigin(
        proposedOrigin,
        size: popupSize,
        visibleFrame: nil
      ),
      proposedOrigin
    )
  }
}

final class PopupPresentationTests: XCTestCase {
  private let primaryScreen = NSRect(x: 0, y: 0, width: 1920, height: 1080)
  private let secondaryScreen = NSRect(x: -1440, y: 0, width: 1440, height: 900)

  func testPresentedPopupOnInactiveSpaceOpensOnCurrentSpace() {
    XCTAssertTrue(PopupPresentation.shouldOpen(
      isPresented: true,
      isOnActiveSpace: false,
      currentScreenFrame: primaryScreen,
      targetScreenFrame: primaryScreen
    ))
  }

  func testPresentedCursorPopupOnDifferentMonitorOpensAtCursor() {
    XCTAssertTrue(PopupPresentation.shouldOpen(
      isPresented: true,
      isOnActiveSpace: true,
      currentScreenFrame: primaryScreen,
      targetScreenFrame: secondaryScreen
    ))
  }

  func testPresentedPopupOnCurrentTargetAllowsShortcutCycling() {
    XCTAssertFalse(PopupPresentation.shouldOpen(
      isPresented: true,
      isOnActiveSpace: true,
      currentScreenFrame: secondaryScreen,
      targetScreenFrame: secondaryScreen
    ))
  }

  func testNonCursorPopupIgnoresScreenDifference() {
    XCTAssertFalse(PopupPresentation.shouldOpen(
      isPresented: true,
      isOnActiveSpace: true,
      currentScreenFrame: primaryScreen,
      targetScreenFrame: nil
    ))
  }

  func testClosedPopupAlwaysOpens() {
    XCTAssertTrue(PopupPresentation.shouldOpen(
      isPresented: false,
      isOnActiveSpace: false,
      currentScreenFrame: nil,
      targetScreenFrame: secondaryScreen
    ))
  }
}

final class PopupWindowLevelTests: XCTestCase {
  func testDialogLevelAppearsAboveChromeAutofill() {
    XCTAssertEqual(popupWindowLevel(for: .dialog), .screenSaver)
    XCTAssertGreaterThan(popupWindowLevel(for: .dialog).rawValue, 999)
  }

  func testSidebarKeepsStatusBarLevel() {
    XCTAssertEqual(popupWindowLevel(for: .sidebar), .statusBar)
    XCTAssertLessThan(
      popupWindowLevel(for: .sidebar).rawValue,
      popupWindowLevel(for: .dialog).rawValue
    )
  }
}
