import XCTest
import Defaults
import SwiftUI
@testable import Maccy

@MainActor
class HistoryItemDecoratorTests: XCTestCase { // swiftlint:disable:this type_body_length
  let boldFont = NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)
  let savedHighlightMatch = Defaults[.highlightMatch]
  let savedImageMaxHeight = Defaults[.imageMaxHeight]

  var firstCopiedAt: Date! {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy/MM/dd HH:mm:ss"
    return formatter.date(from: "2020/07/10 12:31:34")
  }

  var lastCopiedAt: Date! {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy/MM/dd HH:mm:ss"
    return formatter.date(from: "2020/07/10 12:41:34")
  }

  override func setUp() {
    super.setUp()
    Defaults[.highlightMatch] = .bold
    Defaults[.imageMaxHeight] = 40
  }

  override func tearDown() {
    super.tearDown()
    Defaults[.imageMaxHeight] = savedImageMaxHeight
    Defaults[.highlightMatch] = savedHighlightMatch
  }

  func testString() {
    let title = "foo"
    let itemDecorator = historyItemDecorator(title)
    XCTAssertEqual(itemDecorator.title, title)
    XCTAssertNil(itemDecorator.previewImage)
    XCTAssertNil(itemDecorator.thumbnailImage)
  }

  func testRTF() {
    let rtf = NSAttributedString(string: "foo").rtf(
      from: NSRange(0...2),
      documentAttributes: [:]
    )
    let itemDecorator = historyItemDecorator(rtf, .rtf)
    XCTAssertEqual(itemDecorator.title, "foo")
    XCTAssertNil(itemDecorator.previewImage)
    XCTAssertNil(itemDecorator.thumbnailImage)
  }

  func testHTML() {
    let html = "<a href='#'>foo</a>".data(using: .utf8)
    let itemDecorator = historyItemDecorator(html, .html)
    XCTAssertEqual(itemDecorator.title, "foo")
    XCTAssertNil(itemDecorator.previewImage)
    XCTAssertNil(itemDecorator.thumbnailImage)
  }

  func testImage() async {
    let image = NSImage(named: "StatusBarMenuImage")!
    let itemDecorator = historyItemDecorator(image)
    await itemDecorator.sizeImages()
    XCTAssertEqual(itemDecorator.title, "")
    XCTAssertEqual(itemDecorator.previewImage!.size, image.size)
    XCTAssertEqual(itemDecorator.thumbnailImage!.size, image.size)
  }

  // We also need to add test for image with width bigger than max width.
  func testImageWithHeightBiggerThanMaxHeight() async {
    let image = NSImage(named: "NSApplicationIcon")!
    let itemDecorator = historyItemDecorator(image)
    await itemDecorator.sizeImages()
    XCTAssertEqual(itemDecorator.thumbnailImage!.size, NSSize(width: 40, height: 40))
  }

  func testImageSizeUsesOriginalEncodedBytesAndIsNilForText() throws {
    let image = try XCTUnwrap(NSImage(named: "NSInfo"))
    let decorator = historyItemDecorator(image)
    let data = try XCTUnwrap(decorator.item.imageData)

    XCTAssertEqual(
      decorator.imageSize,
      ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
    )
    XCTAssertNil(historyItemDecorator("text").imageSize)
  }

  func testCopyExtractedTextActionEnabledForRecognizedImageText() {
    let item = historyItemDecorator(NSImage(named: "NSInfo")!, recognizedText: "recognized\ntext")
    let action = CopyExtractedTextAction(selection: Selection(items: [item]))

    XCTAssertTrue(action.isVisible)
    XCTAssertFalse(action.isDisabled)
    XCTAssertEqual(action.text, "recognized\ntext")
  }

  func testCopyExtractedTextActionDisabledUntilImageTextIsRecognized() {
    let item = historyItemDecorator(NSImage(named: "NSInfo")!, recognizedText: " \n ")
    let action = CopyExtractedTextAction(selection: Selection(items: [item]))

    XCTAssertTrue(action.isVisible)
    XCTAssertTrue(action.isDisabled)
    XCTAssertNil(action.text)
  }

  func testCopyExtractedTextActionHiddenForTextItems() {
    let action = CopyExtractedTextAction(selection: Selection(items: [historyItemDecorator("text")]))

    XCTAssertFalse(action.isVisible)
    XCTAssertTrue(action.isDisabled)
  }

  func testFile() {
    let url = URL(fileURLWithPath: "/tmp/foo.bar")
    let itemDecorator = historyItemDecorator(url)
    XCTAssertEqual(itemDecorator.title, "file:///tmp/foo.bar")
    XCTAssertNil(itemDecorator.previewImage)
    XCTAssertNil(itemDecorator.thumbnailImage)
  }

  func testFileWithEscapedChars() {
    let url = URL(fileURLWithPath: "/tmp/产品培训/产品培训.txt")
    let itemDecorator = historyItemDecorator(url)
    XCTAssertEqual(itemDecorator.title, "file:///tmp/产品培训/产品培训.txt")
    XCTAssertNil(itemDecorator.previewImage)
    XCTAssertNil(itemDecorator.thumbnailImage)
  }

  func testItemWithoutData() {
    let itemDecorator = historyItemDecorator(nil)
    XCTAssertEqual(itemDecorator.title, "")
    XCTAssertNil(itemDecorator.previewImage)
    XCTAssertNil(itemDecorator.thumbnailImage)
  }

  func testUnpinnedByDefault() {
    let itemDecorator = historyItemDecorator("foo")
    XCTAssertNil(itemDecorator.item.pin)
    XCTAssertFalse(itemDecorator.isPinned)
  }

  func testPin() {
    let itemDecorator = historyItemDecorator("foo")
    itemDecorator.togglePin()
    XCTAssertNotNil(itemDecorator.item.pin)
    XCTAssertTrue(itemDecorator.isPinned)
  }

  func testUnpin() {
    let itemDecorator = historyItemDecorator("foo")
    itemDecorator.togglePin()
    itemDecorator.togglePin()
    XCTAssertNil(itemDecorator.item.pin)
    XCTAssertFalse(itemDecorator.isPinned)
  }

  func testObservationDoesNotRetainDecorator() {
    let item = HistoryItem()
    weak var weakDecorator: HistoryItemDecorator?

    autoreleasepool {
      let decorator = HistoryItemDecorator(item)
      weakDecorator = decorator
      XCTAssertNotNil(weakDecorator)
    }

    withExtendedLifetime(item) {
      XCTAssertNil(weakDecorator)
    }
  }

  func testAttachmentPlaceholdersAreRemovedOnlyFromDisplayTitles() {
    let rawTitle = "日本語\u{FFFC}\u{0301}の\u{FFFC}項目"
    let decorator = historyItemDecorator(rawTitle)
    let safeTitle = "日本語\u{0301}の項目"
    var expected = AttributedString(safeTitle)
    expected[expected.range(of: "項目")!].font = .bold(.body)()

    decorator.highlight("項目", [])

    XCTAssertEqual(decorator.displayTitle, safeTitle)
    XCTAssertEqual(decorator.attributedTitle, expected)
    XCTAssertEqual(decorator.item.title, rawTitle)
    XCTAssertEqual(decorator.item.previewableText, rawTitle)
  }

  func testHighlightUsesCaseInsensitiveExactQueryInsteadOfFuzzyRanges() {
    let itemDecorator = historyItemDecorator("foo bar baz")
    itemDecorator.highlight("BAR", [
      range(from: 1, to: 2, in: itemDecorator),
      range(from: 8, to: 10, in: itemDecorator)
    ])
    var expectedTitle = AttributedString("foo bar baz")
    expectedTitle[expectedTitle.range(of: "bar")!].font = .bold(.body)()
    XCTAssertEqual(itemDecorator.attributedTitle, expectedTitle)
    itemDecorator.highlight("", [])
    XCTAssertEqual(itemDecorator.attributedTitle, nil)
  }

  func testHighlightCanBeDisabled() {
    Defaults[.highlightMatch] = .disabled
    let itemDecorator = historyItemDecorator("foo bar baz")

    itemDecorator.highlight("bar", [])

    XCTAssertNil(itemDecorator.attributedTitle)
  }

  func testPreviewSearchContentKeepsDeepExactMatchVisible() throws {
    let query = "Exact Needle"
    let text = String(repeating: "before ", count: 2_000) + query + String(repeating: " after", count: 2_000)

    let content = PreviewSearchContent(text: text, query: query)

    XCTAssertLessThanOrEqual(content.text.count, PreviewSearchContent.maximumLength)
    let firstRange = try XCTUnwrap(content.matchRanges.first)
    XCTAssertEqual((content.text as NSString).substring(with: firstRange), query)
  }

  func testPreviewSearchContentBoundsRepeatedMatchesInLargeEntries() {
    let content = PreviewSearchContent(text: String(repeating: "needle ", count: 100_000), query: "needle")

    XCTAssertLessThanOrEqual(content.text.count, PreviewSearchContent.maximumLength)
    XCTAssertFalse(content.matchRanges.isEmpty)
    XCTAssertTrue(content.matchRanges.allSatisfy { NSMaxRange($0) <= content.text.utf16.count })
  }

  func testPreviewSearchContentHighlightsEveryCaseInsensitiveExactMatch() {
    let content = PreviewSearchContent(text: "Needle middle NEEDLE", query: "needle")

    XCTAssertEqual(content.matchRanges.count, 2)
    XCTAssertEqual(content.firstMatchRange, content.matchRanges.first)
  }

  func testPreviewViewScrollsToAndHighlightsDeepExactMatch() async throws {
    Defaults[.highlightMatch] = .color
    let query = "Exact Needle"
    let text = String(repeating: "before ", count: 2_000) + query + String(repeating: " after", count: 2_000)
    let textView = try await previewTextView(text: text, query: query)
    let matchRange = (textView.string as NSString).range(of: query)
    XCTAssertNotEqual(matchRange.location, NSNotFound)
    let layoutManager = try XCTUnwrap(textView.layoutManager)
    let textContainer = try XCTUnwrap(textView.textContainer)
    let glyphRange = layoutManager.glyphRange(forCharacterRange: matchRange, actualCharacterRange: nil)
    let matchRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
    XCTAssertTrue(textView.visibleRect.intersects(matchRect))
    let backgroundColor = textView.textStorage?.attribute(
      .backgroundColor,
      at: matchRange.location,
      effectiveRange: nil
    ) as? NSColor
    XCTAssertEqual(backgroundColor, .findHighlightColor)
  }

  func testPreviewViewUsesConfiguredUnderlineStyle() async throws {
    Defaults[.highlightMatch] = .underline
    let query = "Needle"
    let textView = try await previewTextView(text: "Before \(query) after", query: query)
    let matchRange = (textView.string as NSString).range(of: query)
    let underlineStyle = textView.textStorage?.attribute(
      .underlineStyle,
      at: matchRange.location,
      effectiveRange: nil
    ) as? Int

    XCTAssertEqual(underlineStyle, NSUnderlineStyle.single.rawValue)
  }

  func testPreviewViewCanDisableMatchStyling() async throws {
    Defaults[.highlightMatch] = .disabled
    let query = "Needle"
    let textView = try await previewTextView(text: "Before \(query) after", query: query)
    let matchRange = (textView.string as NSString).range(of: query)

    XCTAssertNil(textView.textStorage?.attribute(
      .backgroundColor,
      at: matchRange.location,
      effectiveRange: nil
    ))
    XCTAssertNil(textView.textStorage?.attribute(
      .underlineStyle,
      at: matchRange.location,
      effectiveRange: nil
    ))
  }

  private func previewTextView(text: String, query: String) async throws -> NSTextView {
    let itemDecorator = historyItemDecorator(text)
    let host = NSHostingView(rootView: PreviewItemView(item: itemDecorator, searchQuery: query))
    host.frame = NSRect(x: 0, y: 0, width: 320, height: 400)
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    while ContinuousClock.now < deadline {
      host.layoutSubtreeIfNeeded()
      if let textView = descendant(of: NSTextView.self, in: host),
         textView.string.localizedCaseInsensitiveContains(query) {
        return textView
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("Preview did not finish loading")
    return try XCTUnwrap(descendant(of: NSTextView.self, in: host))
  }

  private func descendant<T: NSView>(of type: T.Type, in view: NSView) -> T? {
    if let match = view as? T { return match }
    return view.subviews.lazy.compactMap { self.descendant(of: type, in: $0) }.first
  }

  private func historyItemDecorator(
    _ value: String?,
    application: String? = "com.apple.finder"
  ) -> HistoryItemDecorator {
    let contents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: value?.data(using: .utf8)
      )
    ]
    let item = HistoryItem()
    Storage.shared.context.insert(item)
    item.contents = contents
    item.title = item.generateTitle()
    item.application = application
    item.firstCopiedAt = firstCopiedAt
    item.lastCopiedAt = lastCopiedAt

    return HistoryItemDecorator(item)
  }

  private func historyItemDecorator(
    _ value: Data?,
    _ type: NSPasteboard.PasteboardType
  ) -> HistoryItemDecorator {
    let contents = [
      HistoryItemContent(
        type: type.rawValue,
        value: value
      )
    ]
    let item = HistoryItem()
    Storage.shared.context.insert(item)
    item.contents = contents
    item.title = item.generateTitle()
    item.application = "com.apple.finder"
    item.firstCopiedAt = firstCopiedAt
    item.lastCopiedAt = lastCopiedAt
    item.numberOfCopies = 2

    return HistoryItemDecorator(item)
  }

  private func historyItemDecorator(
    _ value: NSImage,
    recognizedText: String = ""
  ) -> HistoryItemDecorator {
    let contents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.tiff.rawValue,
        value: value.tiffRepresentation!
      )
    ]
    let item = HistoryItem()
    Storage.shared.context.insert(item)
    item.contents = contents
    item.title = recognizedText
    item.application = "com.apple.finder"
    item.firstCopiedAt = firstCopiedAt
    item.lastCopiedAt = lastCopiedAt
    item.numberOfCopies = 2

    return HistoryItemDecorator(item)
  }

  private func historyItemDecorator(_ value: URL) -> HistoryItemDecorator {
    let contents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.fileURL.rawValue,
        value: value.dataRepresentation
      ),
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: value.lastPathComponent.data(using: .utf8)
      )
    ]
    let item = HistoryItem()
    Storage.shared.context.insert(item)
    item.contents = contents
    item.title = item.generateTitle()
    item.application = "com.apple.finder"
    item.firstCopiedAt = firstCopiedAt
    item.lastCopiedAt = lastCopiedAt
    item.numberOfCopies = 2

    return HistoryItemDecorator(item)
  }

  // swiftlint:disable:next identifier_name
  private func range(from: Int, to: Int, in item: HistoryItemDecorator) -> Range<String.Index> {
    let startIndex = item.title.startIndex
    let lowerBound = item.title.index(startIndex, offsetBy: from)
    let upperBound = item.title.index(startIndex, offsetBy: to + 1)

    return lowerBound..<upperBound
  }
}
