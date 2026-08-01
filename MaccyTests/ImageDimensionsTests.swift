import AppKit
import XCTest
@testable import Maccy

@MainActor
final class ImageDimensionsTests: XCTestCase {
  func testReadsCommonBitmapMetadata() throws {
    XCTAssertEqual(ImageDimensions(width: 37, height: 23).displayValue, "37×23")

    for fileType in [NSBitmapImageRep.FileType.png, .jpeg, .tiff] {
      let data = try bitmapData(fileType: fileType, width: 37, height: 23)

      XCTAssertEqual(ImageDimensions(data: data), ImageDimensions(width: 37, height: 23))
    }
  }

  func testReturnsNilForMissingMetadata() {
    XCTAssertNil(ImageDimensions(data: Data("not an image".utf8)))
  }

  func testReusesCachedOffMainExtraction() async {
    let expected = ImageDimensions(width: 80, height: 60)
    let extractor = ImageDimensionsExtractorSpy(result: expected)
    let item = imageDecorator(extractor: { extractor.extract($0) })

    let first = await item.asyncGetImageDimensions()
    let second = await item.asyncGetImageDimensions()

    XCTAssertEqual(first, expected)
    XCTAssertEqual(second, expected)
    XCTAssertEqual(extractor.callCount, 1)
    XCTAssertFalse(extractor.wasCalledOnMainThread)
  }

  func testCachesMissingMetadata() async {
    let extractor = ImageDimensionsExtractorSpy(result: nil)
    let item = imageDecorator(extractor: { extractor.extract($0) })

    let first = await item.asyncGetImageDimensions()
    let second = await item.asyncGetImageDimensions()

    XCTAssertNil(first)
    XCTAssertNil(second)
    XCTAssertEqual(extractor.callCount, 1)
  }

  func testDimensionsFollowRapidItemChanges() async {
    let staleExtractor = ImageDimensionsExtractorSpy(
      result: ImageDimensions(width: 10, height: 5),
      delay: 0.15
    )
    let currentExtractor = ImageDimensionsExtractorSpy(result: ImageDimensions(width: 40, height: 30))
    let staleItem = imageDecorator(extractor: { staleExtractor.extract($0) })
    let currentItem = imageDecorator(extractor: { currentExtractor.extract($0) })
    let staleTask = Task { await staleItem.asyncGetImageDimensions() }
    let staleExtractionStarted = await eventually { staleExtractor.callCount == 1 }
    XCTAssertTrue(staleExtractionStarted)

    let currentDimensions = await currentItem.asyncGetImageDimensions()
    let staleDimensions = await staleTask.value
    let currentDimensionsAgain = await currentItem.asyncGetImageDimensions()

    XCTAssertEqual(currentDimensions, ImageDimensions(width: 40, height: 30))
    XCTAssertEqual(staleDimensions, ImageDimensions(width: 10, height: 5))
    XCTAssertEqual(currentDimensionsAgain, currentDimensions)
    XCTAssertEqual(currentExtractor.callCount, 1)
  }

  private func bitmapData(
    fileType: NSBitmapImageRep.FileType,
    width: Int,
    height: Int
  ) throws -> Data {
    let representation = try XCTUnwrap(NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: width,
      pixelsHigh: height,
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    ))
    return try XCTUnwrap(representation.representation(using: fileType, properties: [:]))
  }

  private func imageDecorator(extractor: @escaping ImageDimensionsExtractor) -> HistoryItemDecorator {
    let image = NSImage(named: "NSInfo")!
    let item = HistoryItem(contents: [
      HistoryItemContent(type: NSPasteboard.PasteboardType.tiff.rawValue, value: image.tiffRepresentation!)
    ])
    Storage.shared.context.insert(item)
    return HistoryItemDecorator(item, imageDimensionsExtractor: extractor)
  }

  private func eventually(_ condition: @escaping @MainActor () -> Bool) async -> Bool {
    for _ in 0..<100 {
      if condition() {
        return true
      }
      try? await Task.sleep(for: .milliseconds(10))
    }
    return false
  }
}

private final class ImageDimensionsExtractorSpy: @unchecked Sendable {
  private let lock = NSLock()
  private let result: ImageDimensions?
  private let delay: TimeInterval
  private var storedCallCount = 0
  private var storedWasCalledOnMainThread = false

  init(result: ImageDimensions?, delay: TimeInterval = 0) {
    self.result = result
    self.delay = delay
  }

  func extract(_: Data) -> ImageDimensions? {
    lock.lock()
    storedCallCount += 1
    storedWasCalledOnMainThread = storedWasCalledOnMainThread || Thread.isMainThread
    lock.unlock()

    if delay > 0 {
      Thread.sleep(forTimeInterval: delay)
    }
    return result
  }

  var callCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return storedCallCount
  }

  var wasCalledOnMainThread: Bool {
    lock.lock()
    defer { lock.unlock() }
    return storedWasCalledOnMainThread
  }
}
