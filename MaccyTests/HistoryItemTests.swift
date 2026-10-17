import XCTest
import Defaults
@testable import Maccy

// swiftlint:disable force_try
@MainActor
class HistoryItemTests: XCTestCase {
  func testTitleForString() {
    let title = "foo"
    let item = historyItem(title)
    XCTAssertEqual(item.title, title)
  }

  func testTitleWithWhitespaces() {
    let title = "   foo bar   "
    let item = historyItem(title)
    XCTAssertEqual(item.title, "···foo bar···")
  }

  func testTitleWithNewlines() {
    let title = "\nfoo\nbar\n"
    let item = historyItem(title)
    XCTAssertEqual(item.title, "⏎foo⏎bar⏎")
  }

  func testTitleWithTabs() {
    let title = "\tfoo\tbar\t"
    let item = historyItem(title)
    XCTAssertEqual(item.title, "⇥foo⇥bar⇥")
  }

  func testTitleWithRTF() {
    let rtf = NSAttributedString(string: "foo").rtf(
      from: NSRange(0...2),
      documentAttributes: [:]
    )
    let item = historyItem(rtf, .rtf)
    XCTAssertEqual(item.title, "foo")
  }

  func testTitleWithHTML() {
    let html = "<a href='#'>foo</a>".data(using: .utf8)
    let item = historyItem(html, .html)
    XCTAssertEqual(item.title, "foo")
  }

  func testImage() {
    let image = NSImage(named: "NSBluetoothTemplate")!
    let item = historyItem(image)
    XCTAssertEqual(item.title, "")
  }

  func testFile() {
    let url = URL(fileURLWithPath: "/tmp/foo.bar")
    let item = historyItem(url)
    XCTAssertEqual(item.title, "file:///tmp/foo.bar")
  }

  func testFileWithEscapedChars() {
    let url = URL(fileURLWithPath: "/tmp/产品培训/产品培训.txt")
    let item = historyItem(url)
    XCTAssertEqual(item.title, "file:///tmp/产品培训/产品培训.txt")
  }

  func testTextFromUniversalClipboard() {
    let url = URL(fileURLWithPath: "/tmp/foo.bar")
    let fileURLContent = HistoryItemContent(
      type: NSPasteboard.PasteboardType.fileURL.rawValue,
      value: url.dataRepresentation
    )
    let textContent = HistoryItemContent(
      type: NSPasteboard.PasteboardType.string.rawValue,
      value: url.lastPathComponent.data(using: .utf8)
    )
    let universalClipboardContent = HistoryItemContent(
      type: NSPasteboard.PasteboardType.universalClipboard.rawValue,
      value: "".data(using: .utf8)
    )
    let item = HistoryItem()
    Storage.shared.context.insert(item)
    item.contents = [fileURLContent, textContent, universalClipboardContent]
    item.title = item.generateTitle()
    XCTAssertEqual(item.title, "foo.bar")
  }

  func testImageFromUniversalClipboard() {
    let url = Bundle(for: type(of: self)).url(forResource: "guy", withExtension: "jpeg")!
    let fileURLContent = HistoryItemContent(
      type: NSPasteboard.PasteboardType.fileURL.rawValue,
      value: url.dataRepresentation
    )
    let universalClipboardContent = HistoryItemContent(
      type: NSPasteboard.PasteboardType.universalClipboard.rawValue,
      value: "".data(using: .utf8)
    )
    let item = HistoryItem()
    Storage.shared.context.insert(item)
    item.contents = [fileURLContent, universalClipboardContent]
    XCTAssertEqual(item.image!.tiffRepresentation, NSImage(data: try! Data(contentsOf: url))!.tiffRepresentation)
  }

  func testFileFromUniversalClipboard() {
    let url = URL(fileURLWithPath: "/tmp/foo.bar")
    let fileURLContent = HistoryItemContent(
      type: NSPasteboard.PasteboardType.fileURL.rawValue,
      value: url.dataRepresentation
    )
    let universalClipboardContent = HistoryItemContent(
      type: NSPasteboard.PasteboardType.universalClipboard.rawValue,
      value: "".data(using: .utf8)
    )
    let item = HistoryItem()
    Storage.shared.context.insert(item)
    item.contents = [fileURLContent, universalClipboardContent]
    item.title = item.generateTitle()
    XCTAssertEqual(item.title, "file:///tmp/foo.bar")
  }

  func testItemWithoutData() {
    let item = historyItem(nil)
    XCTAssertEqual(item.title, "")
  }

  func testSeveralItemsCanHaveEmptyPin() {
    let item1 = historyItem("foo")
    item1.pin = ""
    let item2 = historyItem("bar")
    item2.pin = ""
    XCTAssertNoThrow(try Storage.shared.context.save())
    XCTAssertEqual(item1.pin, "")
    XCTAssertEqual(item2.pin, "")
  }

  private func historyItem(_ value: String?) -> HistoryItem {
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

    return item
  }

  private func historyItem(_ data: Data?, _ type: NSPasteboard.PasteboardType) -> HistoryItem {
    let contents = [
      HistoryItemContent(
        type: type.rawValue,
        value: data
      )
    ]
    let item = HistoryItem()
    Storage.shared.context.insert(item)
    item.contents = contents
    item.title = item.generateTitle()

    return item
  }

  private func historyItem(_ value: NSImage) -> HistoryItem {
    let contents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.tiff.rawValue,
        value: value.tiffRepresentation!
      )
    ]
    let item = HistoryItem()
    Storage.shared.context.insert(item)
    item.contents = contents
    item.title = item.generateTitle()

    return item
  }

  private func historyItem(_ value: URL) -> HistoryItem {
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

    return item
  }
}

@MainActor
class SwiftDataHistoryStoreTests: XCTestCase {
  let store = SwiftDataHistoryStore()

  override func setUpWithError() throws {
    try store.deleteAll()
  }

  override func tearDownWithError() throws {
    try store.deleteAll()
  }

  func testLoadAllReturnsInsertedItems() throws {
    let itemCount = try store.countItems()
    let contentCount = try store.countContents()
    let item = historyItem("foo")

    try store.insert(item)

    XCTAssertTrue(try store.loadAll().contains { $0 === item })
    XCTAssertEqual(try store.countItems(), itemCount + 1)
    XCTAssertEqual(try store.countContents(), contentCount + 1)
  }

  func testAssignedPinsReturnsUniquePinsAndIgnoresUnpinnedItems() throws {
    let first = historyItem("first")
    first.pin = "b"
    let duplicate = historyItem("duplicate")
    duplicate.pin = "b"
    let second = historyItem("second")
    second.pin = "c"
    try store.insert(first)
    try store.insert(duplicate)
    try store.insert(second)
    try store.insert(historyItem("unpinned"))

    XCTAssertEqual(try store.assignedPins(), ["b", "c"])
  }

  func testLoadDuplicateCandidatesReturnsExistingItemsAndExcludesRequestedItem() throws {
    let first = historyItem("foo")
    let second = historyItem("bar")
    let probe = historyItem("baz")
    try store.insert(first)
    try store.insert(second)
    try store.insert(probe)

    let candidates = try store.loadDuplicateCandidates(for: probe)

    XCTAssertEqual(candidates.count, 2)
    XCTAssertTrue(candidates.contains { $0 === first })
    XCTAssertTrue(candidates.contains { $0 === second })
    XCTAssertFalse(candidates.contains { $0 === probe })
  }

  func testDeleteRemovesItemAndContents() throws {
    let item = historyItem("foo")
    try store.insert(item)
    let itemCount = try store.countItems()
    let contentCount = try store.countContents()

    try store.delete(item)

    XCTAssertFalse(try store.loadAll().contains { $0 === item })
    XCTAssertEqual(try store.countItems(), itemCount - 1)
    XCTAssertEqual(try store.countContents(), contentCount - 1)
  }

  func testDeleteUnpinnedPreservesPinnedItemsThenDeleteAllRemovesEverything() throws {
    let pinned = historyItem("foo")
    pinned.pin = "f"
    let unpinned = historyItem("bar")
    try store.insert(pinned)
    try store.insert(unpinned)

    try store.deleteUnpinned()

    XCTAssertTrue(try store.loadAll().contains { $0 === pinned })
    XCTAssertFalse(try store.loadAll().contains { $0 === unpinned })

    try store.deleteAll()

    XCTAssertFalse(try store.loadAll().contains { $0 === pinned })
  }

  private func historyItem(_ value: String) -> HistoryItem {
    let contents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: value.data(using: .utf8)
      )
    ]
    let item = HistoryItem()
    item.contents = contents
    item.title = item.generateTitle()

    return item
  }
}

@MainActor
class SwiftDataPopupHistoryStoreTests: XCTestCase {
  let legacyStore = SwiftDataHistoryStore()
  lazy var store = SwiftDataPopupHistoryStore(historyStore: legacyStore)

  override func setUpWithError() throws {
    try legacyStore.deleteAll()
  }

  override func tearDownWithError() throws {
    try legacyStore.deleteAll()
  }

  func testLoadInitialRowsMapsLegacyItemsIntoPopupRows() throws {
    let pinned = historyItem("pinned")
    pinned.application = "com.example.Pinned"
    pinned.firstCopiedAt = Date(timeIntervalSince1970: 1)
    pinned.lastCopiedAt = Date(timeIntervalSince1970: 2)
    pinned.numberOfCopies = 3
    pinned.pin = "p"
    let recent = historyItem("recent")
    try legacyStore.insert(pinned)
    try legacyStore.insert(recent)

    let page = try store.loadInitialRows(recentLimit: 1)

    XCTAssertEqual(page.pinnedRows.map(\.title), ["pinned"])
    XCTAssertEqual(page.recentRows.map(\.title), ["recent"])
    let row = try XCTUnwrap(page.pinnedRows.first)
    XCTAssertEqual(row.source, .legacy(ObjectIdentifier(pinned)))
    XCTAssertEqual(row.applicationBundleIdentifier, "com.example.Pinned")
    XCTAssertEqual(row.firstCopiedAt, Date(timeIntervalSince1970: 1))
    XCTAssertEqual(row.lastCopiedAt, Date(timeIntervalSince1970: 2))
    XCTAssertEqual(row.numberOfCopies, 3)
    XCTAssertEqual(row.pin, "p")
    XCTAssertEqual(row.contents, [
      PopupHistoryRowContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        size: 6,
        hasPayload: true
      )
    ])
    XCTAssertTrue(try store.materialize(row) === pinned)
  }

  func testAssignedPinsMatchesLegacyStore() throws {
    let first = historyItem("first")
    first.pin = "b"
    let duplicate = historyItem("duplicate")
    duplicate.pin = "b"
    let second = historyItem("second")
    second.pin = "c"
    try legacyStore.insert(first)
    try legacyStore.insert(duplicate)
    try legacyStore.insert(second)

    XCTAssertEqual(try store.assignedPins(), ["b", "c"])
  }

  private func historyItem(_ value: String) -> HistoryItem {
    let item = HistoryItem()
    item.contents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: value.data(using: .utf8)
      )
    ]
    item.title = item.generateTitle()
    return item
  }
}

@MainActor
class PopupHistoryStoreSeamTests: XCTestCase {
  let savedPageSize = Defaults[.popupRecentPageSize]
  let savedSize = Defaults[.size]
  let savedSortBy = Defaults[.sortBy]
  let savedSearchMode = Defaults[.searchMode]
  private var legacyStore: RecordingLegacyHistoryStore!
  private var popupStore: RecordingPopupHistoryStore!

  override func setUp() {
    super.setUp()
    Defaults[.popupRecentPageSize] = 2
    Defaults[.size] = 10
    Defaults[.sortBy] = .lastCopiedAt
    Defaults[.searchMode] = .exact
    legacyStore = RecordingLegacyHistoryStore()
    popupStore = RecordingPopupHistoryStore()
  }

  override func tearDown() {
    legacyStore = nil
    popupStore = nil
    Defaults[.popupRecentPageSize] = savedPageSize
    Defaults[.size] = savedSize
    Defaults[.sortBy] = savedSortBy
    Defaults[.searchMode] = savedSearchMode
    super.tearDown()
  }

  func testHistoryLoadUsesPopupStoreRowsInsteadOfLegacyLoadAll() async throws {
    let older = historyItem("older", lastCopiedAt: 1)
    let newer = historyItem("newer", lastCopiedAt: 2)
    let rows = [PopupHistoryRow(legacyItem: older), PopupHistoryRow(legacyItem: newer)]
    popupStore.page = PopupHistoryPage(pinnedRows: [], recentRows: rows)
    let history = History(historyStore: legacyStore, popupHistoryStore: popupStore)

    try await history.load()

    XCTAssertEqual(popupStore.loadedRecentLimits, [2])
    XCTAssertEqual(popupStore.materializedRowIDs, rows.map(\.id))
    XCTAssertFalse(legacyStore.didLoadAll)
    XCTAssertEqual(history.items.map(\.item.title), ["newer", "older"])
  }

  func testHistoryLoadKeepsHealthyRowsWhenOneRowCannotMaterialize() async throws {
    let broken = historyItem("broken", lastCopiedAt: 2)
    let healthy = historyItem("healthy", lastCopiedAt: 1)
    let rows = [PopupHistoryRow(legacyItem: broken), PopupHistoryRow(legacyItem: healthy)]
    popupStore.page = PopupHistoryPage(pinnedRows: [], recentRows: rows)
    popupStore.failedMaterializationRowIDs.insert(rows[0].id)
    let history = History(historyStore: legacyStore, popupHistoryStore: popupStore)

    try await history.load()

    XCTAssertEqual(popupStore.materializedRowIDs, rows.map(\.id))
    XCTAssertEqual(history.items.map(\.item.title), ["healthy"])
  }

  func testAvailablePinsReturnsAllSupportedPinsWhenStoreIsEmpty() {
    let history = History(historyStore: legacyStore, popupHistoryStore: popupStore)

    XCTAssertEqual(history.availablePins, HistoryItem.supportedPins.sorted())
    XCTAssertEqual(popupStore.assignedPinsCallCount, 1)
  }

  func testAvailablePinsRemainStoreBackedWhenVisibleItemsAreFiltered() async throws {
    let visible = historyItem("visible", lastCopiedAt: 1)
    visible.pin = "b"
    popupStore.page = PopupHistoryPage(
      pinnedRows: [PopupHistoryRow(legacyItem: visible)],
      recentRows: []
    )
    popupStore.assignedPinSet = ["b", "c"]
    let history = History(historyStore: legacyStore, popupHistoryStore: popupStore)
    try await history.load()

    XCTAssertFalse(history.availablePins.contains("b"))
    XCTAssertFalse(history.availablePins.contains("c"))

    history.items = []

    XCTAssertFalse(history.availablePins.contains("b"))
    XCTAssertFalse(history.availablePins.contains("c"))
    XCTAssertEqual(popupStore.assignedPinsCallCount, 4)
  }

  func testHistoryAppendsNextRecentPageOnDemand() async throws {
    let newest = historyItem("newest", lastCopiedAt: 3)
    let middle = historyItem("middle", lastCopiedAt: 2)
    let oldest = historyItem("oldest", lastCopiedAt: 1)
    let firstRows = [PopupHistoryRow(legacyItem: newest), PopupHistoryRow(legacyItem: middle)]
    let nextRows = [PopupHistoryRow(legacyItem: oldest)]
    let cursor = PopupHistoryPageCursor.archive(ArchiveRecentPageCursor(lastCopiedAt: "2", id: 2))
    popupStore.page = PopupHistoryPage(pinnedRows: [], recentRows: firstRows, nextRecentCursor: cursor)
    popupStore.nextRecentPage = PopupHistoryRecentPage(rows: nextRows, nextCursor: nil)
    let history = History(historyStore: legacyStore, popupHistoryStore: popupStore)

    try await history.load()
    let loaded = await history.loadMoreRecentRowsIfNeeded(after: history.unpinnedItems.last)

    XCTAssertTrue(loaded)
    XCTAssertEqual(popupStore.loadedMoreRecentLimits, [2])
    XCTAssertEqual(popupStore.loadedMoreRecentCursors, [cursor])
    XCTAssertEqual(history.items.map(\.item.title), ["newest", "middle", "oldest"])
    XCTAssertFalse(legacyStore.didLoadAll)
  }

  func testHistoryDefersNextRecentPageUntilPrefetchThreshold() async throws {
    Defaults[.popupRecentPageSize] = 20
    Defaults[.size] = 50
    let firstRows = (0..<20).map { index in
      PopupHistoryRow(legacyItem: historyItem(
        "item \(index)",
        lastCopiedAt: TimeInterval(20 - index)
      ))
    }
    let nextRows = [PopupHistoryRow(legacyItem: historyItem("older", lastCopiedAt: 0))]
    let cursor = PopupHistoryPageCursor.archive(ArchiveRecentPageCursor(lastCopiedAt: "1", id: 1))
    popupStore.page = PopupHistoryPage(pinnedRows: [], recentRows: firstRows, nextRecentCursor: cursor)
    popupStore.nextRecentPage = PopupHistoryRecentPage(rows: nextRows, nextCursor: nil)
    let history = History(historyStore: legacyStore, popupHistoryStore: popupStore)

    try await history.load()
    let beforeThresholdLoaded = await history.loadMoreRecentRowsIfNeeded(
      after: history.unpinnedItems[History.recentPagePrefetchDistance - 1]
    )
    let atThresholdLoaded = await history.loadMoreRecentRowsIfNeeded(
      after: history.unpinnedItems[History.recentPagePrefetchDistance]
    )

    XCTAssertFalse(beforeThresholdLoaded)
    XCTAssertTrue(atThresholdLoaded)
    XCTAssertEqual(popupStore.loadedMoreRecentLimits, [20])
    XCTAssertEqual(popupStore.loadedMoreRecentCursors, [cursor])
  }

  func testHistorySearchUsesArchiveSearchStoreRows() async throws {
    let cached = historyItem("cached", lastCopiedAt: 1)
    let result = historyItem("needle result", lastCopiedAt: 2)
    let resultRow = PopupHistoryRow(legacyItem: result)
    popupStore.page = PopupHistoryPage(pinnedRows: [], recentRows: [PopupHistoryRow(legacyItem: cached)])
    popupStore.searchPages["needle"] = PopupHistorySearchPage(rows: [resultRow], nextOffset: nil)
    let history = History(historyStore: legacyStore, popupHistoryStore: popupStore)

    try await history.load()
    history.searchQuery = "needle"
    XCTAssertEqual(history.searchStatus, .searching)
    try await Task.sleep(nanoseconds: 400_000_000)

    XCTAssertEqual(popupStore.searchRequests.map(\.query), ["needle"])
    XCTAssertEqual(history.items.map(\.item.title), ["needle result"])
    XCTAssertEqual(history.all.map(\.item.title), ["cached"])
    XCTAssertEqual(history.searchStatus, .succeeded)
    try await Task.sleep(for: SearchStatus.successVisibilityDuration + .milliseconds(200))
    XCTAssertEqual(history.searchStatus, .idle)
  }

  func testHistorySearchReportsFailureAndClearsStatusWithQuery() async throws {
    popupStore.failedSearchQueries.insert("needle")
    let history = History(historyStore: legacyStore, popupHistoryStore: popupStore)

    try await history.load()
    history.searchQuery = "needle"
    XCTAssertEqual(history.searchStatus, .searching)
    try await Task.sleep(nanoseconds: 400_000_000)
    XCTAssertEqual(history.searchStatus, .failed)
    try await Task.sleep(for: SearchStatus.successVisibilityDuration + .milliseconds(200))
    XCTAssertEqual(history.searchStatus, .failed)

    history.searchQuery = ""
    XCTAssertEqual(history.searchStatus, .idle)
  }

  func testHistorySearchCancelsStaleArchiveQueriesBeforePublishing() async throws {
    let oldResult = historyItem("old result", lastCopiedAt: 1)
    let newResult = historyItem("new result", lastCopiedAt: 2)
    popupStore.searchPages["old"] = PopupHistorySearchPage(
      rows: [PopupHistoryRow(legacyItem: oldResult)],
      nextOffset: nil
    )
    popupStore.searchPages["new"] = PopupHistorySearchPage(
      rows: [PopupHistoryRow(legacyItem: newResult)],
      nextOffset: nil
    )
    popupStore.searchDelays["old"] = 500_000_000
    let history = History(historyStore: legacyStore, popupHistoryStore: popupStore)

    try await history.load()
    history.searchQuery = "old"
    XCTAssertEqual(history.searchStatus, .searching)
    try await Task.sleep(nanoseconds: 300_000_000)
    history.searchQuery = "new"
    XCTAssertEqual(history.searchStatus, .searching)
    try await Task.sleep(nanoseconds: 700_000_000)

    XCTAssertEqual(popupStore.searchRequests.map(\.query), ["old", "new"])
    XCTAssertEqual(history.items.map(\.item.title), ["new result"])
    XCTAssertEqual(history.searchStatus, .succeeded)
  }

}

extension PopupHistoryStoreSeamTests {
  func testSpecialSymbolChangePreservesRecognizedImageTitle() async throws {
    let savedSymbols = Defaults[.showSpecialSymbols]
    let savedOCR = Defaults[.recognizeTextInImages]
    Defaults[.showSpecialSymbols] = false
    Defaults[.recognizeTextInImages] = false
    defer {
      Defaults[.showSpecialSymbols] = savedSymbols
      Defaults[.recognizeTextInImages] = savedOCR
    }
    let text = historyItem("hello\nworld", lastCopiedAt: 1)
    let image = HistoryItem(contents: [HistoryItemContent(
      type: NSPasteboard.PasteboardType.tiff.rawValue,
      value: try XCTUnwrap(NSImage(named: "NSInfo")?.tiffRepresentation)
    )])
    image.title = "recognized image text"
    popupStore.page = PopupHistoryPage(
      pinnedRows: [], recentRows: [PopupHistoryRow(legacyItem: text), PopupHistoryRow(legacyItem: image)]
    )
    let history = History(historyStore: legacyStore, popupHistoryStore: popupStore)
    try await history.load()
    try await Task.sleep(for: .milliseconds(25))
    Defaults[.showSpecialSymbols] = true
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    while text.title != "hello⏎world", ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTAssertEqual(text.title, "hello⏎world")
    XCTAssertEqual(image.title, "recognized image text")
    XCTAssertEqual(history.items.first(where: { $0.hasImage })?.title, "recognized image text")
  }

  func testCapturedCopyModifiersSurviveAsyncSelectionWithoutStrippingFormatting() async throws {
    let savedPaste = Defaults[.pasteByDefault]
    let savedFormatting = Defaults[.removeFormattingByDefault]
    Defaults[.pasteByDefault] = false
    Defaults[.removeFormattingByDefault] = true
    let board = NSPasteboard.general
    let previous: [NSPasteboardItem] = board.pasteboardItems?.map { source in
      let copy = NSPasteboardItem()
      for type in source.types {
        if let data = source.data(forType: type) { copy.setData(data, forType: type) }
      }
      return copy
    } ?? []
    defer {
      Defaults[.pasteByDefault] = savedPaste
      Defaults[.removeFormattingByDefault] = savedFormatting
      board.clearContents()
      board.writeObjects(previous)
    }
    let value = "synthetic formatted copy"
    let rtf = try XCTUnwrap(NSAttributedString(string: value).rtf(
      from: NSRange(location: 0, length: value.utf16.count), documentAttributes: [:]
    ))
    let item = HistoryItem(contents: [
      HistoryItemContent(type: NSPasteboard.PasteboardType.string.rawValue, value: Data(value.utf8)),
      HistoryItemContent(type: NSPasteboard.PasteboardType.rtf.rawValue, value: rtf)
    ])
    let history = History(historyStore: legacyStore, popupHistoryStore: popupStore)
    let capturedFlags: NSEvent.ModifierFlags = .command // Copy-only; never inject a paste event.
    let task = Task { @MainActor in
      try await Task.sleep(for: .milliseconds(25))
      history.select(HistoryItemDecorator(item), flags: capturedFlags)
    }
    try await task.value
    XCTAssertEqual(board.string(forType: .string), value)
    XCTAssertEqual(board.data(forType: .rtf), rtf)
  }

  func testHistoryCancelSearchDuringDebounceKeepsPreviousResults() async throws {
    let cached = historyItem("cached", lastCopiedAt: 1)
    popupStore.page = PopupHistoryPage(pinnedRows: [], recentRows: [PopupHistoryRow(legacyItem: cached)])
    let history = History(historyStore: legacyStore, popupHistoryStore: popupStore)
    try await history.load()

    history.searchQuery = "pending"
    XCTAssertTrue(history.cancelSearch())
    try await Task.sleep(for: .milliseconds(400))

    XCTAssertTrue(popupStore.searchRequests.isEmpty)
    XCTAssertEqual(history.items.map(\.item.title), ["cached"])
    XCTAssertEqual(history.searchQuery, "pending")
    XCTAssertEqual(history.searchStatus, .idle)
    XCTAssertFalse(history.cancelSearch())
  }

  func testHistoryKeepsNavigationDuringSearchAndRejectsCancelledResponse() async throws {
    let rows = ["first", "second"].enumerated().map { index, title in
      PopupHistoryRow(legacyItem: historyItem(title, lastCopiedAt: TimeInterval(index)))
    }
    popupStore.page = PopupHistoryPage(pinnedRows: [], recentRows: rows)
    popupStore.searchPages["pending"] = PopupHistorySearchPage(rows: [], nextOffset: nil)
    popupStore.searchDelays["pending"] = 800_000_000
    popupStore.ignoreSearchCancellation = true
    let history = History(historyStore: legacyStore, popupHistoryStore: popupStore)
    try await history.load()
    let previousItems = history.items
    let navigator = NavigationManager(history: history, footer: Footer())
    navigator.highlightFirst()

    history.searchQuery = "pending"
    try await Task.sleep(for: .milliseconds(400))
    XCTAssertEqual(popupStore.searchRequests.map(\.query), ["pending"])
    navigator.highlightNext()
    XCTAssertEqual(navigator.leadSelection, previousItems[1].id)
    XCTAssertEqual(history.items, previousItems)

    XCTAssertTrue(history.cancelSearch())
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(history.items, previousItems)
    XCTAssertEqual(navigator.leadSelection, previousItems[1].id)
    XCTAssertEqual(history.searchStatus, .idle)
  }

  func testHistoryDeleteUsesPopupStoreRowMutation() async throws {
    let item = historyItem("delete me", lastCopiedAt: 1)
    let row = PopupHistoryRow(legacyItem: item)
    popupStore.page = PopupHistoryPage(pinnedRows: [], recentRows: [row])
    let history = History(historyStore: legacyStore, popupHistoryStore: popupStore)

    try await history.load()
    history.delete(history.items.first)

    XCTAssertEqual(popupStore.deletedRowIDs, [row.id])
    XCTAssertEqual(history.items.map(\.item.title), [])
  }

  func testHistoryTogglePinUsesPopupStoreRowMutation() async throws {
    let item = historyItem("pin me", lastCopiedAt: 1)
    let row = PopupHistoryRow(legacyItem: item)
    popupStore.page = PopupHistoryPage(pinnedRows: [], recentRows: [row])
    popupStore.assignedPinSet = ["b"]
    let history = History(historyStore: legacyStore, popupHistoryStore: popupStore)

    try await history.load()
    let decorator = try XCTUnwrap(history.items.first)
    history.togglePin(decorator)

    XCTAssertEqual(popupStore.pinnedRows.map(\.id), [row.id])
    XCTAssertEqual(popupStore.pinnedRows.first?.pin, decorator.item.pin)
    XCTAssertNotNil(decorator.item.pin)
    XCTAssertNotEqual(decorator.item.pin, "b")
  }

  func testHistoryClearUsesPopupStoreUnpinnedMutationAndPreservesPinnedRows() async throws {
    let pinned = historyItem("pinned", lastCopiedAt: 2)
    pinned.pin = "p"
    let recent = historyItem("recent", lastCopiedAt: 1)
    let pinnedRow = PopupHistoryRow(legacyItem: pinned)
    let recentRow = PopupHistoryRow(legacyItem: recent)
    let cursor = PopupHistoryPageCursor.archive(ArchiveRecentPageCursor(lastCopiedAt: "1", id: 1))
    popupStore.page = PopupHistoryPage(pinnedRows: [pinnedRow], recentRows: [recentRow], nextRecentCursor: cursor)
    let history = History(historyStore: legacyStore, popupHistoryStore: popupStore)

    try await history.load()
    history.clear()

    XCTAssertEqual(popupStore.deleteUnpinnedCallCount, 1)
    XCTAssertFalse(legacyStore.didDeleteUnpinned)
    XCTAssertEqual(history.items.map(\.item.title), ["pinned"])
    XCTAssertFalse(history.hasMoreRecentRows)
  }

  func testHistoryClearAllUsesPopupStoreMutationAndClearsRows() async throws {
    let pinned = historyItem("pinned", lastCopiedAt: 2)
    pinned.pin = "p"
    let recent = historyItem("recent", lastCopiedAt: 1)
    popupStore.page = PopupHistoryPage(
      pinnedRows: [PopupHistoryRow(legacyItem: pinned)],
      recentRows: [PopupHistoryRow(legacyItem: recent)]
    )
    let history = History(historyStore: legacyStore, popupHistoryStore: popupStore)

    try await history.load()
    history.clearAll()

    XCTAssertEqual(popupStore.deleteAllCallCount, 1)
    XCTAssertFalse(legacyStore.didDeleteAll)
    XCTAssertEqual(history.items, [])
    XCTAssertFalse(history.hasMoreRecentRows)
  }

  private func historyItem(_ value: String, lastCopiedAt: TimeInterval) -> HistoryItem {
    let item = HistoryItem()
    item.contents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: value.data(using: .utf8)
      )
    ]
    item.firstCopiedAt = Date(timeIntervalSince1970: lastCopiedAt)
    item.lastCopiedAt = Date(timeIntervalSince1970: lastCopiedAt)
    item.title = item.generateTitle()
    return item
  }
}

private enum RecordingPopupHistoryStoreError: Error {
  case materializationFailed
  case searchFailed
}

@MainActor
private final class RecordingPopupHistoryStore: PopupHistoryStore, ArchiveSearchHistoryStore {
  var loadedRecentLimits: [Int] = []
  var loadedMoreRecentCursors: [PopupHistoryPageCursor] = []
  var loadedMoreRecentLimits: [Int] = []
  var materializedRowIDs: [String] = []
  var deletedRowIDs: [String] = []
  var deleteUnpinnedCallCount = 0
  var deleteAllCallCount = 0
  var assignedPinSet = Set<String>()
  var assignedPinsCallCount = 0
  var pinnedRows: [(id: String, pin: String?)] = []
  var searchRequests: [ArchiveSearchRequest] = []
  var searchPages: [String: PopupHistorySearchPage] = [:]
  var searchDelays: [String: UInt64] = [:]
  var ignoreSearchCancellation = false
  var failedSearchQueries = Set<String>()
  var failedMaterializationRowIDs = Set<String>()
  var page = PopupHistoryPage(pinnedRows: [], recentRows: [])
  var nextRecentPage = PopupHistoryRecentPage(rows: [], nextCursor: nil)

  func loadInitialRows(recentLimit: Int) throws -> PopupHistoryPage {
    loadedRecentLimits.append(recentLimit)
    return page
  }

  func loadMoreRecentRows(after cursor: PopupHistoryPageCursor, limit: Int) throws -> PopupHistoryRecentPage {
    loadedMoreRecentCursors.append(cursor)
    loadedMoreRecentLimits.append(limit)
    return nextRecentPage
  }

  func materialize(_ row: PopupHistoryRow) throws -> HistoryItem {
    materializedRowIDs.append(row.id)
    if failedMaterializationRowIDs.contains(row.id) {
      throw RecordingPopupHistoryStoreError.materializationFailed
    }
    guard let item = row.materializeLegacyItem() else {
      throw PopupHistoryStoreError.unsupportedRow(row.id)
    }
    return item
  }

  func search(_ request: ArchiveSearchRequest) async throws -> PopupHistorySearchPage {
    searchRequests.append(request)
    if let delay = searchDelays[request.query] {
      do {
        try await Task.sleep(nanoseconds: delay)
      } catch {
        if !ignoreSearchCancellation { throw error }
      }
    }
    if failedSearchQueries.contains(request.query) {
      throw RecordingPopupHistoryStoreError.searchFailed
    }
    return searchPages[request.query] ?? PopupHistorySearchPage(rows: [], nextOffset: nil)
  }

  func assignedPins() throws -> Set<String> {
    assignedPinsCallCount += 1
    return assignedPinSet
  }

  func delete(_ row: PopupHistoryRow) throws {
    deletedRowIDs.append(row.id)
  }

  func deleteUnpinned() throws {
    deleteUnpinnedCallCount += 1
  }

  func deleteAll() throws {
    deleteAllCallCount += 1
  }

  func setPin(_ row: PopupHistoryRow, pin: String?) throws {
    pinnedRows.append((id: row.id, pin: pin))
  }
}

@MainActor
private final class RecordingLegacyHistoryStore: LegacyHistoryStore {
  var didLoadAll = false
  var didDeleteUnpinned = false
  var didDeleteAll = false

  func loadAll() throws -> [HistoryItem] {
    didLoadAll = true
    return []
  }

  func assignedPins() throws -> Set<String> { [] }

  func loadDuplicateCandidates(for _: HistoryItem) throws -> [HistoryItem] { [] }
  func insert(_: HistoryItem) throws {}
  func delete(_: HistoryItem) throws {}
  func deleteUnpinned() throws { didDeleteUnpinned = true }
  func deleteAll() throws { didDeleteAll = true }
  func countItems() throws -> Int { 0 }
  func countContents() throws -> Int { 0 }
}

@MainActor
class DuplicateCandidateLookupTests: XCTestCase {
  let savedSize = Defaults[.size]
  let savedSortBy = Defaults[.sortBy]
  private let store = DuplicateCandidateHistoryStore()
  private var history: History!

  override func setUpWithError() throws {
    try SwiftDataHistoryStore().deleteAll()
    Defaults[.size] = 10
    Defaults[.sortBy] = .firstCopiedAt
    store.reset()
    history = History(
      historyStore: store,
      popupHistoryStore: SwiftDataPopupHistoryStore(historyStore: store)
    )
  }

  override func tearDownWithError() throws {
    history = nil
    try SwiftDataHistoryStore().deleteAll()
    Defaults[.size] = savedSize
    Defaults[.sortBy] = savedSortBy
  }

  func testExactDuplicateCandidateMergesCopyCountAndExistingMetadata() {
    let existing = historyItem("foo")
    existing.application = "Xcode.app"
    existing.numberOfCopies = 3
    existing.title = "Existing title"
    store.duplicateCandidates = [existing]

    let incoming = historyItem("foo")
    incoming.application = "Maccy.app"
    let added = history.add(incoming)

    XCTAssertTrue(store.didLoadDuplicateCandidates)
    XCTAssertEqual(history.items, [added])
    XCTAssertEqual(added.item.numberOfCopies, 4)
    XCTAssertEqual(added.item.title, "Existing title")
    XCTAssertEqual(added.item.application, "Xcode.app")
  }

  func testDuplicateCandidateCleansPreviewResourcesBeforeStorageDeletion() {
    let existing = historyItem("foo")
    let removedDecorator = history.add(existing)
    let thumbnailTask = Task<(), Error> { try await Task.sleep(for: .seconds(60)) }
    let previewTask = Task<(), Error> { try await Task.sleep(for: .seconds(60)) }
    removedDecorator.thumbnailImageGenerationTask = thumbnailTask
    removedDecorator.previewImageGenerationTask = previewTask
    removedDecorator.thumbnailImage = NSImage(size: NSSize(width: 1, height: 1))
    removedDecorator.previewImage = NSImage(size: NSSize(width: 1, height: 1))
    store.duplicateCandidates = [existing]

    var deletedExpectedItem = false
    var tasksCancelledBeforeDeletion = false
    var resourcesReleasedBeforeDeletion = false
    store.onDelete = { deletedItem in
      deletedExpectedItem = deletedItem === existing
      tasksCancelledBeforeDeletion = thumbnailTask.isCancelled && previewTask.isCancelled
      resourcesReleasedBeforeDeletion =
        removedDecorator.thumbnailImageGenerationTask == nil &&
        removedDecorator.previewImageGenerationTask == nil &&
        removedDecorator.thumbnailImage == nil &&
        removedDecorator.previewImage == nil
    }

    history.add(historyItem("foo"))

    XCTAssertTrue(deletedExpectedItem)
    XCTAssertTrue(tasksCancelledBeforeDeletion)
    XCTAssertTrue(resourcesReleasedBeforeDeletion)
    XCTAssertFalse(history.items.contains(removedDecorator))
  }

  func testSubsetDuplicateCandidateUsesExistingSupersetContents() {
    let supersetContents = [
      content(.string, "one"),
      content(.rtf, "two")
    ]
    let existing = historyItem(contents: supersetContents)
    store.duplicateCandidates = [existing]

    let incoming = historyItem(contents: [content(.string, "one")])
    let added = history.add(incoming)

    XCTAssertEqual(history.items, [added])
    XCTAssertEqual(Set(added.item.contents), Set(supersetContents))
  }

  func testModifiedPasteboardMarkerKeepsModifiedContentsInsteadOfMergingOriginalSessionItem() {
    history.add(historyItem("foo"))

    let modifiedItem = historyItem("bar")
    modifiedItem.contents.append(HistoryItemContent(
      type: NSPasteboard.PasteboardType.modified.rawValue,
      value: String(Clipboard.shared.changeCount).data(using: .utf8)
    ))
    let added = history.add(modifiedItem)

    XCTAssertEqual(history.items, [added])
    XCTAssertEqual(added.item.text, "bar")
  }

  private func historyItem(_ value: String) -> HistoryItem {
    historyItem(contents: [content(.string, value)])
  }

  private func historyItem(contents: [HistoryItemContent]) -> HistoryItem {
    let item = HistoryItem()
    item.contents = contents
    item.numberOfCopies = 1
    item.title = item.generateTitle()
    return item
  }

  private func content(_ type: NSPasteboard.PasteboardType, _ value: String) -> HistoryItemContent {
    HistoryItemContent(
      type: type.rawValue,
      value: value.data(using: .utf8)
    )
  }
}

@MainActor
private final class DuplicateCandidateHistoryStore: LegacyHistoryStore {
  var didLoadDuplicateCandidates = false
  var duplicateCandidates: [HistoryItem] = []
  var onDelete: ((HistoryItem) -> Void)?
  private var items: [HistoryItem] = []

  func reset() {
    didLoadDuplicateCandidates = false
    duplicateCandidates = []
    onDelete = nil
    items = []
  }

  func loadAll() throws -> [HistoryItem] {
    items
  }

  func assignedPins() throws -> Set<String> {
    Set(items.compactMap(\.pin))
  }

  func loadDuplicateCandidates(for _: HistoryItem) throws -> [HistoryItem] {
    didLoadDuplicateCandidates = true
    return duplicateCandidates
  }

  func insert(_ item: HistoryItem) throws {
    items.append(item)
  }

  func delete(_ item: HistoryItem) throws {
    onDelete?(item)
    items.removeAll { $0 === item }
  }

  func deleteUnpinned() throws {
    items.removeAll { $0.pin == nil }
  }

  func deleteAll() throws {
    items.removeAll()
  }

  func countItems() throws -> Int {
    items.count
  }

  func countContents() throws -> Int {
    items.flatMap(\.contents).count
  }
}
// swiftlint:enable force_try
