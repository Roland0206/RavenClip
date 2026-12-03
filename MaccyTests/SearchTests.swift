import XCTest
import Defaults
@testable import Maccy

class SearchTests: XCTestCase {
  let savedSearchMode = Defaults[.searchMode]
  var items: [Search.Searchable]!

  override func tearDown() {
    super.tearDown()
    Defaults[.searchMode] = savedSearchMode
  }

  @MainActor
  func testSimpleSearch() { // swiftlint:disable:this function_body_length
    Defaults[.searchMode] = Search.Mode.exact
    items = [
      HistoryItemDecorator(historyItemWithTitle("foo bar baz")),
      HistoryItemDecorator(historyItemWithTitle("foo bar zaz")),
      HistoryItemDecorator(historyItemWithTitle("xxx yyy zzz"))
    ]

    XCTAssertEqual(search(""), [
      Search.SearchResult(score: nil, object: items[0], ranges: []),
      Search.SearchResult(score: nil, object: items[1], ranges: []),
      Search.SearchResult(score: nil, object: items[2], ranges: [])
    ])
    XCTAssertEqual(search("z"), [
      Search.SearchResult(
        score: nil,
        object: items[0],
        ranges: [range(from: 10, to: 10, in: items[0])]
      ),
      Search.SearchResult(
        score: nil,
        object: items[1],
        ranges: [range(from: 8, to: 8, in: items[1])]
      ),
      Search.SearchResult(
        score: nil,
        object: items[2],
        ranges: [range(from: 8, to: 8, in: items[2])]
      )
    ])
    XCTAssertEqual(search("foo"), [
      Search.SearchResult(
        score: nil,
        object: items[0],
        ranges: [range(from: 0, to: 2, in: items[0])]
      ),
      Search.SearchResult(
        score: nil,
        object: items[1],
        ranges: [range(from: 0, to: 2, in: items[1])]
      )
    ])
    XCTAssertEqual(search("za"), [
      Search.SearchResult(
        score: nil,
        object: items[1],
        ranges: [range(from: 8, to: 9, in: items[1])]
      )
    ])
    XCTAssertEqual(search("yyy"), [
      Search.SearchResult(
        score: nil,
        object: items[2],
        ranges: [range(from: 4, to: 6, in: items[2])]
      )
    ])
    XCTAssertEqual(search("fbb"), [])
    XCTAssertEqual(search("m"), [])
  }

  @MainActor
  func testFuzzySearch() { // swiftlint:disable:this function_body_length
    Defaults[.searchMode] = Search.Mode.fuzzy
    items = [
      HistoryItemDecorator(historyItemWithTitle("foo bar baz")),
      HistoryItemDecorator(historyItemWithTitle("foo bar zaz")),
      HistoryItemDecorator(historyItemWithTitle("xxx yyy zzz"))
    ]

    XCTAssertEqual(search(""), [
      Search.SearchResult(score: nil, object: items[0], ranges: []),
      Search.SearchResult(score: nil, object: items[1], ranges: []),
      Search.SearchResult(score: nil, object: items[2], ranges: [])
    ])
    XCTAssertEqual(search("z"), [
      Search.SearchResult(
        score: 0.08,
        object: items[1],
        ranges: [range(from: 8, to: 8, in: items[1]), range(from: 10, to: 10, in: items[1])]
      ),
      Search.SearchResult(
        score: 0.08,
        object: items[2],
        ranges: [range(from: 8, to: 10, in: items[2])]
      ),
      Search.SearchResult(
        score: 0.1,
        object: items[0],
        ranges: [range(from: 10, to: 10, in: items[0])]
      )
    ])
    XCTAssertEqual(search("foo"), [
      Search.SearchResult(
        score: 0.0,
        object: items[0],
        ranges: [range(from: 0, to: 2, in: items[0])]
      ),
      Search.SearchResult(
        score: 0.0,
        object: items[1],
        ranges: [range(from: 0, to: 2, in: items[1])]
      )
    ])
    XCTAssertEqual(search("za"), [
      Search.SearchResult(
        score: 0.08,
        object: items[1],
        ranges: [range(from: 5, to: 5, in: items[1]), range(from: 8, to: 9, in: items[1])]
      ),
      Search.SearchResult(
        score: 0.54,
        object: items[0],
        ranges: [range(from: 5, to: 5, in: items[0]), range(from: 9, to: 10, in: items[0])]
      ),
      Search.SearchResult(
        score: 0.58,
        object: items[2],
        ranges: [range(from: 8, to: 10, in: items[2])]
      )
    ])
    XCTAssertEqual(search("yyy"), [
      Search.SearchResult(
        score: 0.04,
        object: items[2],
        ranges: [range(from: 4, to: 6, in: items[2])]
      )
    ])
    XCTAssertEqual(search("fbb"), [
      Search.SearchResult(
        score: 0.6666666666666666,
        object: items[0],
        ranges: [
          range(from: 0, to: 0, in: items[0]),
          range(from: 4, to: 4, in: items[0]),
          range(from: 8, to: 8, in: items[0])
        ]
      ),
      Search.SearchResult(
        score: 0.6666666666666666,
        object: items[1],
        ranges: [range(from: 0, to: 0, in: items[1]), range(from: 4, to: 4, in: items[1])])
    ])
    XCTAssertEqual(search("m"), [])
  }

  @MainActor
  func testRegexpSearch() { // swiftlint:disable:this function_body_length
    Defaults[.searchMode] = Search.Mode.regexp
    items = [
      HistoryItemDecorator(historyItemWithTitle("foo bar baz")),
      HistoryItemDecorator(historyItemWithTitle("foo bar zaz")),
      HistoryItemDecorator(historyItemWithTitle("xxx yyy zzz"))
    ]

    XCTAssertEqual(search(""), [
      Search.SearchResult(score: nil, object: items[0], ranges: []),
      Search.SearchResult(score: nil, object: items[1], ranges: []),
      Search.SearchResult(score: nil, object: items[2], ranges: [])
    ])
    XCTAssertEqual(search("z+"), [
      Search.SearchResult(
        score: nil,
        object: items[0],
        ranges: [range(from: 10, to: 10, in: items[0])]
      ),
      Search.SearchResult(
        score: nil,
        object: items[1],
        ranges: [range(from: 8, to: 8, in: items[1])]
      ),
      Search.SearchResult(
        score: nil,
        object: items[2],
        ranges: [range(from: 8, to: 10, in: items[2])]
      )
    ])
    XCTAssertEqual(search("z*"), [
      Search.SearchResult(
        score: nil,
        object: items[0],
        ranges: [range(from: 0, to: -1, in: items[0])]
      ),
      Search.SearchResult(
        score: nil,
        object: items[1],
        ranges: [range(from: 0, to: -1, in: items[1])]
      ),
      Search.SearchResult(
        score: nil,
        object: items[2],
        ranges: [range(from: 0, to: -1, in: items[2])]
      )
    ])
    XCTAssertEqual(search("^foo"), [
      Search.SearchResult(
        score: nil,
        object: items[0], ranges: [range(from: 0, to: 2, in: items[0])]
      ),
      Search.SearchResult(
        score: nil,
        object: items[1], ranges: [range(from: 0, to: 2, in: items[1])]
      )
    ])
    XCTAssertEqual(search(" za"), [
      Search.SearchResult(
        score: nil,
        object: items[1],
        ranges: [range(from: 7, to: 9, in: items[1])]
      )
    ])
    XCTAssertEqual(search("[y]+"), [
      Search.SearchResult(
        score: nil,
        object: items[2],
        ranges: [range(from: 4, to: 6, in: items[2])]
      )
    ])
    XCTAssertEqual(search("fbb"), [])
    XCTAssertEqual(search("m"), [])
  }

  @MainActor
  func testRemovingSelectedRowMakesRemainingRowLead() {
    let history = History(popupHistoryStore: ControlledSearchStore())
    let navigator = NavigationManager(history: history, footer: Footer())
    let first = HistoryItemDecorator(HistoryItem(contents: []))
    let second = HistoryItemDecorator(HistoryItem(contents: []))
    history.items = [first, second]
    navigator.select(item: first)
    navigator.addToSelection(item: second)
    XCTAssertEqual(navigator.leadSelection, second.id)

    navigator.addToSelection(item: second)

    XCTAssertEqual(navigator.selection.items.map(\.id), [first.id])
    XCTAssertEqual(navigator.leadSelection, first.id)
  }

  @MainActor
  func testArchiveSearchPublishesFastMatchesAndKeepsSelectionWhenArchiveFinishes() async throws {
    Defaults[.searchMode] = .fuzzy
    let store = ControlledSearchStore()
    let history = History(popupHistoryStore: store)
    let state = AppState(history: history, footer: Footer())
    let first = store.makeRow("needle newest")
    let second = store.makeRow("needle second")
    let older = store.makeRow("needle older")
    store.fastRows = [first, second]
    history.searchQuery = "nee"

    try await waitFor { history.items.map(\.id) == [first.id, second.id] }
    XCTAssertEqual(history.searchStatus, .searching)
    XCTAssertEqual(state.navigator.leadSelection, first.id)
    state.navigator.select(id: second.id)
    store.completeArchive(with: [older, first])

    try await waitFor { history.searchStatus == .succeeded }
    XCTAssertEqual(history.items.map(\.id), [first.id, second.id, older.id])
    XCTAssertEqual(state.navigator.leadSelection, second.id)
    let currentSecond = try XCTUnwrap(history.items.first { $0.id == second.id })
    XCTAssertTrue(state.navigator.selection.first === currentSecond)
  }

  @MainActor
  func testClearingQueryRejectsLateFastAndArchiveResults() async throws {
    Defaults[.searchMode] = .exact
    let store = ControlledSearchStore()
    store.holdFastResults = true
    let history = History(popupHistoryStore: store)
    let stale = store.makeRow("stale item")
    history.searchQuery = "stale"
    try await waitFor { store.waitingForFast && store.waitingForArchive }
    XCTAssertTrue(history.isAwaitingSearchResults)
    XCTAssertTrue(history.cancelSearch())
    store.completeFast(with: [stale])
    store.completeArchive(with: [stale])
    await Task.yield()
    await Task.yield()
    XCTAssertTrue(history.items.isEmpty)
    XCTAssertEqual(history.searchStatus, .idle)
  }

  @MainActor
  private func waitFor(_ predicate: () -> Bool) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(2)
    while !predicate() {
      guard clock.now < deadline else { throw TestTimeout() }
      try await Task.sleep(for: .milliseconds(5))
    }
  }

  private struct TestTimeout: Error {}

  private func search(_ string: String) -> [Search.SearchResult] {
    return Search().search(string: string, within: items)
  }

  // swiftlint:disable:next identifier_name
  private func range(from: Int, to: Int, in item: HistoryItemDecorator) -> Range<String.Index> {
    let startIndex = item.title.startIndex
    let lowerBound = item.title.index(startIndex, offsetBy: from)
    let upperBound = item.title.index(startIndex, offsetBy: to + 1)

    return lowerBound..<upperBound
  }

  @MainActor
  private func historyItemWithTitle(_ value: String?) -> HistoryItem {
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
}

@MainActor
private final class ControlledSearchStore: ArchiveSearchHistoryStore {
  var fastRows: [PopupHistoryRow] = []
  var holdFastResults = false
  private var fastContinuation: CheckedContinuation<[PopupHistoryRow], Never>?
  private var archiveContinuation: CheckedContinuation<[PopupHistoryRow], Never>?
  private var archiveRows: [PopupHistoryRow]?
  var waitingForFast: Bool { fastContinuation != nil }
  var waitingForArchive: Bool { archiveContinuation != nil }

  func makeRow(_ title: String) -> PopupHistoryRow {
    let item = HistoryItem(contents: [HistoryItemContent(type: "public.utf8-plain-text", value: Data(title.utf8))])
    item.title = title
    return PopupHistoryRow(legacyItem: item)
  }

  func cachedTextSearch(query: String, scope: ArchiveTextCacheScope, limit: Int, prefix: Bool) async throws -> [PopupHistoryRow] {
    if !holdFastResults { return fastRows }
    return await withCheckedContinuation { fastContinuation = $0 }
  }

  func search(_ request: ArchiveSearchRequest) async throws -> PopupHistorySearchPage {
    let rows: [PopupHistoryRow]
    if let archiveRows {
      rows = archiveRows
    } else {
      rows = await withCheckedContinuation { archiveContinuation = $0 }
    }
    return PopupHistorySearchPage(rows: rows, nextOffset: nil)
  }

  func completeFast(with rows: [PopupHistoryRow]) {
    fastContinuation?.resume(returning: rows)
    fastContinuation = nil
    holdFastResults = false
    fastRows = rows
  }

  func completeArchive(with rows: [PopupHistoryRow]) {
    archiveContinuation?.resume(returning: rows)
    archiveContinuation = nil
    archiveRows = rows
  }

  func loadInitialRows(recentLimit: Int) throws -> PopupHistoryPage {
    PopupHistoryPage(pinnedRows: [], recentRows: [])
  }

  func loadMoreRecentRows(after cursor: PopupHistoryPageCursor, limit: Int) throws -> PopupHistoryRecentPage {
    PopupHistoryRecentPage(rows: [], nextCursor: nil)
  }

  func materialize(_ row: PopupHistoryRow) throws -> HistoryItem {
    try XCTUnwrap(row.materializeLegacyItem())
  }

  func assignedPins() throws -> Set<String> { [] }
  func delete(_ row: PopupHistoryRow) throws {}
  func deleteUnpinned() throws {}
  func deleteAll() throws {}
  func setPin(_ row: PopupHistoryRow, pin: String?) throws {}
}
