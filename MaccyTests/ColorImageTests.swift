import XCTest
import AppKit
import Defaults
@testable import Maccy

@MainActor
class ColorImageTests: XCTestCase {
  private let savedShowColorSwatches = Defaults[.showColorSwatches]

  override func setUp() {
    super.setUp()
    Defaults.reset(.showColorSwatches)
  }

  override func tearDown() {
    Defaults[.showColorSwatches] = savedShowColorSwatches
    super.tearDown()
  }

  func testColorImageFromShortHex() {
    XCTAssertNotNil(ColorImage.from("fff"))
  }

  func testColorFromFullHex() {
    XCTAssertNotNil(ColorImage.from("#ff8942"))
  }

  func testColorFromNotHex() {
    XCTAssertNil(ColorImage.from("foo"))
  }

  func testColorSwatchesAreShownByDefault() {
    let item = historyItemDecorator("#ff8942")

    XCTAssertTrue(Defaults[.showColorSwatches])
    XCTAssertNotNil(item.accessoryImage(showColorSwatches: Defaults[.showColorSwatches]))
  }

  func testEnabledColorSwatchesReuseCachedImage() {
    var generationCount = 0
    let image = NSImage(size: NSSize(width: 12, height: 12))
    let item = historyItemDecorator("#ff8942") { _ in
      generationCount += 1
      return image
    }

    let first = item.accessoryImage(showColorSwatches: true)
    let second = item.accessoryImage(showColorSwatches: true)

    XCTAssertIdentical(first, image)
    XCTAssertIdentical(second, image)
    XCTAssertEqual(generationCount, 1)
  }

  func testDisabledColorSwatchesAvoidParsingAndPrewarming() {
    Defaults[.showColorSwatches] = false
    var generationCount = 0
    let item = historyItemDecorator("#ff8942") { _ in
      generationCount += 1
      return NSImage(size: NSSize(width: 12, height: 12))
    }

    item.prewarmPreviewContent()
    let image = item.accessoryImage(showColorSwatches: Defaults[.showColorSwatches])

    XCTAssertNil(image)
    XCTAssertEqual(generationCount, 0)
    XCTAssertEqual(item.title, "#ff8942")
  }

  func testDisabledColorSwatchesDoNotAffectImageThumbnails() async {
    Defaults[.showColorSwatches] = false
    let image = NSImage(named: "NSInfo")!
    let item = historyItemDecorator(image)

    await item.sizeImages()

    XCTAssertNotNil(item.thumbnailImage)
    XCTAssertEqual(item.title, "")
  }

  func testPreferenceChangeRevealsSwatchWithoutRecreatingItem() {
    var generationCount = 0
    let item = historyItemDecorator("#ff8942") { _ in
      generationCount += 1
      return NSImage(size: NSSize(width: 12, height: 12))
    }

    XCTAssertNil(item.accessoryImage(showColorSwatches: false))
    XCTAssertNotNil(item.accessoryImage(showColorSwatches: true))
    XCTAssertEqual(generationCount, 1)
  }

  func testNonColorContentDoesNotShowSwatch() {
    let item = historyItemDecorator("ordinary text")

    XCTAssertNil(item.accessoryImage(showColorSwatches: true))
    XCTAssertEqual(item.title, "ordinary text")
  }

  private func historyItemDecorator(
    _ title: String,
    generator: @escaping AccessoryImageGenerator = { ColorImage.from($0) }
  ) -> HistoryItemDecorator {
    let item = HistoryItem()
    Storage.shared.context.insert(item)
    item.title = title
    return HistoryItemDecorator(item, accessoryImageGenerator: generator)
  }

  private func historyItemDecorator(_ image: NSImage) -> HistoryItemDecorator {
    let item = HistoryItem(contents: [
      HistoryItemContent(type: NSPasteboard.PasteboardType.tiff.rawValue, value: image.tiffRepresentation)
    ])
    Storage.shared.context.insert(item)
    return HistoryItemDecorator(item)
  }
}

class SlideoutControllerLayoutTests: XCTestCase {
  func testClampedWidthsShrinksSlideoutBeforeContent() {
    let controller = SlideoutController(onContentResize: { _ in }, onSlideoutResize: { _ in })

    let widths = controller.clampedWidths(
      contentWidth: 300,
      slideoutWidth: 700,
      visibleWidth: 800,
      state: .open
    )

    XCTAssertEqual(widths.content, 300)
    XCTAssertEqual(widths.slideout, 500)
    XCTAssertEqual(widths.content + widths.slideout, 800)
  }

  func testClampedWidthsKeepsContentAboveMinimumWhenBothWidthsAreTooLarge() {
    let controller = SlideoutController(onContentResize: { _ in }, onSlideoutResize: { _ in })

    let widths = controller.clampedWidths(
      contentWidth: 450,
      slideoutWidth: 400,
      visibleWidth: 500,
      state: .open
    )

    XCTAssertGreaterThanOrEqual(widths.content, controller.minimumContentWidth)
    XCTAssertEqual(widths.content + widths.slideout, 500)
  }

  func testClampedFrameStaysInsideVisibleFrame() {
    let controller = SlideoutController(onContentResize: { _ in }, onSlideoutResize: { _ in })
    let visibleFrame = NSRect(x: 10, y: 20, width: 1000, height: 800)
    let frame = NSRect(x: 800, y: 700, width: 300, height: 200)

    XCTAssertEqual(
      controller.clampedFrame(frame, to: visibleFrame),
      NSRect(x: 710, y: 620, width: 300, height: 200)
    )
  }
}

class SidebarPositionTests: XCTestCase {
  let visibleFrame = NSRect(x: 10, y: 20, width: 1000, height: 800)
  let contentSize = NSSize(width: 300, height: 200)

  func testLeftSidebarFrameFitsContent() {
    XCTAssertEqual(
      SidebarPosition.left.frame(contentSize: contentSize, visibleFrame: visibleFrame, size: .fitContent),
      NSRect(x: 10, y: 20, width: 300, height: 200)
    )
  }

  func testRightSidebarFrameFitsContent() {
    XCTAssertEqual(
      SidebarPosition.right.frame(contentSize: contentSize, visibleFrame: visibleFrame, size: .fitContent),
      NSRect(x: 710, y: 20, width: 300, height: 200)
    )
  }

  func testTopSidebarFrameFitsContent() {
    XCTAssertEqual(
      SidebarPosition.top.frame(contentSize: contentSize, visibleFrame: visibleFrame, size: .fitContent),
      NSRect(x: 10, y: 620, width: 300, height: 200)
    )
  }

  func testBottomSidebarFrameFitsContent() {
    XCTAssertEqual(
      SidebarPosition.bottom.frame(contentSize: contentSize, visibleFrame: visibleFrame, size: .fitContent),
      NSRect(x: 10, y: 20, width: 300, height: 200)
    )
  }

  func testLeftSidebarFrameFillsVisibleHeight() {
    XCTAssertEqual(
      SidebarPosition.left.frame(contentSize: contentSize, visibleFrame: visibleFrame, size: .fillAvailableSpace),
      NSRect(x: 10, y: 20, width: 300, height: 800)
    )
  }

  func testRightSidebarFrameFillsVisibleHeight() {
    XCTAssertEqual(
      SidebarPosition.right.frame(contentSize: contentSize, visibleFrame: visibleFrame, size: .fillAvailableSpace),
      NSRect(x: 710, y: 20, width: 300, height: 800)
    )
  }

  func testTopSidebarFrameFillsVisibleWidth() {
    XCTAssertEqual(
      SidebarPosition.top.frame(contentSize: contentSize, visibleFrame: visibleFrame, size: .fillAvailableSpace),
      NSRect(x: 10, y: 620, width: 1000, height: 200)
    )
  }

  func testBottomSidebarFrameFillsVisibleWidth() {
    XCTAssertEqual(
      SidebarPosition.bottom.frame(contentSize: contentSize, visibleFrame: visibleFrame, size: .fillAvailableSpace),
      NSRect(x: 10, y: 20, width: 1000, height: 200)
    )
  }
}
