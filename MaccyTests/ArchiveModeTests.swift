import AppKit
import XCTest
@testable import Maccy

@MainActor
final class ArchiveModeTests: XCTestCase {
  func testInitialLoadUsesBoundedPageAndKeepsNextPageCursor() async {
    let store = FakeArchiveBrowsingStore(initialRows: [row("one"), row("two"), row("three")])
    let viewModel = ArchiveModeViewModel(store: store, pageSize: 2)

    await viewModel.loadFirstPage()

    XCTAssertEqual(store.initialPageLimits, [2])
    XCTAssertEqual(viewModel.rows.map(\.title), ["one", "two"])
    XCTAssertTrue(viewModel.hasMore)
  }

  func testSearchUsesArchiveSearchRequestsAndOffsets() async {
    let store = FakeArchiveBrowsingStore(initialRows: [])
    store.searchPages[0] = PopupHistorySearchPage(rows: [row("match one"), row("match two")], nextOffset: 2)
    store.searchPages[2] = PopupHistorySearchPage(rows: [row("match three")], nextOffset: nil)
    let viewModel = ArchiveModeViewModel(store: store, pageSize: 2)
    viewModel.query = "match"
    XCTAssertEqual(viewModel.searchStatus, .searching)

    await viewModel.loadFirstPage()
    await viewModel.loadNextPage()

    XCTAssertEqual(store.searchRequests.map(\.query), ["match", "match"])
    XCTAssertEqual(store.searchRequests.map(\.offset), [0, 2])
    XCTAssertEqual(store.searchRequests.map(\.limit), [2, 2])
    XCTAssertEqual(viewModel.rows.map(\.title), ["match one", "match two", "match three"])
    XCTAssertFalse(viewModel.hasMore)
    XCTAssertEqual(viewModel.searchStatus, .succeeded)
    try? await Task.sleep(for: SearchStatus.successVisibilityDuration + .milliseconds(200))
    XCTAssertEqual(viewModel.searchStatus, .idle)
  }

  func testSearchFailureUpdatesStatusAndClearingQueryResetsIt() async {
    let store = FakeArchiveBrowsingStore(initialRows: [])
    store.searchError = ArchiveModeTestError.searchFailed
    let viewModel = ArchiveModeViewModel(store: store, pageSize: 2)

    viewModel.query = "match"
    XCTAssertEqual(viewModel.searchStatus, .searching)
    await viewModel.loadFirstPage()
    XCTAssertEqual(viewModel.searchStatus, .failed)
    try? await Task.sleep(for: SearchStatus.successVisibilityDuration + .milliseconds(200))
    XCTAssertEqual(viewModel.searchStatus, .failed)

    viewModel.query = ""
    XCTAssertEqual(viewModel.searchStatus, .idle)
  }

  func testStaleSearchResponseDoesNotReplaceNewerResults() async {
    let store = DelayedSearchArchiveBrowsingStore()
    let viewModel = ArchiveModeViewModel(store: store, pageSize: 2)

    viewModel.query = "old"
    XCTAssertEqual(viewModel.searchStatus, .searching)
    let oldTask = Task { await viewModel.loadFirstPage() }
    await store.waitForSearch(query: "old")

    viewModel.query = "new"
    XCTAssertEqual(viewModel.searchStatus, .searching)
    let newTask = Task { await viewModel.loadFirstPage() }
    await store.waitForSearch(query: "new")

    store.finishSearch(query: "new", rows: [row("new result")])
    await newTask.value

    XCTAssertEqual(viewModel.rows.map(\.title), ["new result"])
    XCTAssertEqual(viewModel.searchStatus, .succeeded)

    store.finishSearch(query: "old", rows: [row("old result")])
    await oldTask.value

    XCTAssertEqual(viewModel.rows.map(\.title), ["new result"])
    XCTAssertEqual(viewModel.searchStatus, .succeeded)
  }

  func testPendingSearchKeepsSelectionAndCanBeCancelledWithoutLosingRows() async {
    let store = DelayedSearchArchiveBrowsingStore()
    let viewModel = ArchiveModeViewModel(store: store, pageSize: 2)
    let previousRows = [row("one"), row("two")]
    viewModel.rows = previousRows
    viewModel.selectedRowID = previousRows[0].id
    viewModel.state = .loaded
    viewModel.query = "pending"
    let revision = viewModel.searchRevision
    let task = Task { await viewModel.loadFirstPage() }
    await store.waitForSearch(query: "pending")

    XCTAssertEqual(viewModel.selectedRowID, previousRows[0].id)
    XCTAssertTrue(viewModel.canActOnSelection)
    viewModel.moveSelection(by: 1)
    XCTAssertEqual(viewModel.selectedRowID, previousRows[1].id)
    XCTAssertTrue(viewModel.cancelSearch())
    XCTAssertNotEqual(viewModel.searchRevision, revision)
    XCTAssertEqual(viewModel.query, "pending")
    XCTAssertEqual(viewModel.state, .loaded)
    XCTAssertEqual(viewModel.searchStatus, .idle)

    store.finishSearch(query: "pending", rows: [row("stale result")])
    await task.value
    XCTAssertEqual(viewModel.rows, previousRows)
    XCTAssertEqual(viewModel.selectedRowID, previousRows[1].id)
    XCTAssertEqual(viewModel.searchStatus, .idle)
    XCTAssertFalse(viewModel.cancelSearch())
  }

  func testCancelSearchInvalidatesDebouncedRequest() {
    let viewModel = ArchiveModeViewModel(store: FakeArchiveBrowsingStore(initialRows: []))
    viewModel.query = "pending"
    let revision = viewModel.searchRevision

    XCTAssertTrue(viewModel.cancelSearch())
    XCTAssertNotEqual(viewModel.searchRevision, revision)
    XCTAssertEqual(viewModel.searchStatus, .idle)
  }

  func testChangingContentFilterRestartsSearchAndKeepsFilterOnNextPage() async {
    let store = FakeArchiveBrowsingStore(initialRows: [])
    let viewModel = ArchiveModeViewModel(store: store, pageSize: 1)
    store.searchPages[0] = PopupHistorySearchPage(rows: [row("all")], nextOffset: 1)
    viewModel.query = "match"
    await viewModel.loadFirstPage()
    XCTAssertTrue(viewModel.hasMore)

    viewModel.contentFilter = .files
    XCTAssertFalse(viewModel.hasMore)
    XCTAssertNil(viewModel.selectedRowID)

    store.searchPages[0] = PopupHistorySearchPage(rows: [row("first file")], nextOffset: 1)
    store.searchPages[1] = PopupHistorySearchPage(rows: [row("second file")], nextOffset: nil)
    await viewModel.loadFirstPage()
    await viewModel.loadNextPage()

    XCTAssertEqual(store.searchRequests.map(\.contentFilter), [.all, .files, .files])
    XCTAssertEqual(store.searchRequests.map(\.offset), [0, 0, 1])
    XCTAssertEqual(viewModel.rows.map(\.title), ["first file", "second file"])
  }

  func testChangingSelectionCancelsOldPreviewWithoutClearingNewLoadingState() async {
    let store = FakeArchiveBrowsingStore(initialRows: [row("old"), row("new")])
    let viewModel = ArchiveModeViewModel(store: store)
    var previews: [String: CheckedContinuation<HistoryItem, Error>] = [:]
    var cancelledTitles: [String] = []
    store.loadPreview = { row in
      let item = try await withCheckedThrowingContinuation { previews[row.title] = $0 }
      if Task.isCancelled { cancelledTitles.append(row.title) }
      return item
    }
    await viewModel.loadFirstPage()
    let oldTask = Task { await viewModel.loadSelectedPreview() }
    while previews["old"] == nil { await Task.yield() }

    viewModel.moveSelection(by: 1)
    let newTask = Task { await viewModel.loadSelectedPreview() }
    while previews["new"] == nil { await Task.yield() }
    previews.removeValue(forKey: "old")?.resume(returning: store.itemsByTitle["old"]!)
    await oldTask.value

    XCTAssertEqual(cancelledTitles, ["old"])
    XCTAssertNil(viewModel.selectedItem)
    XCTAssertTrue(viewModel.isLoadingPreview)

    previews.removeValue(forKey: "new")?.resume(returning: store.itemsByTitle["new"]!)
    await newTask.value

    XCTAssertFalse(viewModel.isLoadingPreview)
    XCTAssertEqual(viewModel.selectedItem?.item?.title, "new")
  }

  func testPastePermissionShowsNoticeOnlyForDeniedExplicitPaste() {
    var notices = 0
    XCTAssertFalse(Accessibility.authorizePaste(isTrusted: false) { notices += 1 })
    XCTAssertTrue(Accessibility.authorizePaste(isTrusted: true) { notices += 1 })
    XCTAssertEqual(notices, 1)
  }

  func testPreviewMaterializesOnlyAfterSelectionLoads() async {
    let store = FakeArchiveBrowsingStore(initialRows: [row("lazy")])
    let viewModel = ArchiveModeViewModel(store: store, pageSize: 10)

    await viewModel.loadFirstPage()

    XCTAssertEqual(store.materializedRowIDs, [])

    await viewModel.loadSelectedPreview()

    XCTAssertEqual(store.materializedRowIDs, [viewModel.rows[0].id])
    XCTAssertEqual(viewModel.selectedItem?.title, "lazy")
  }

  func testDeleteRemovesSelectedRowWithoutReloadingFullCorpus() async {
    let store = FakeArchiveBrowsingStore(initialRows: [row("delete me"), row("keep me")])
    let viewModel = ArchiveModeViewModel(store: store, pageSize: 10)

    await viewModel.loadFirstPage()
    let selectedID = viewModel.rows[0].id
    await viewModel.deleteSelected()

    XCTAssertEqual(store.deletedRowIDs, [selectedID])
    XCTAssertEqual(viewModel.rows.map(\.title), ["keep me"])
  }

  func testPinToggleExcludesAssignedPinOutsideLoadedRows() async {
    let store = FakeArchiveBrowsingStore(initialRows: [row("unpinned")])
    store.assignedPinSet = ["b"]
    let viewModel = ArchiveModeViewModel(store: store, pageSize: 10)

    await viewModel.loadFirstPage()
    await viewModel.togglePinSelected()

    XCTAssertEqual(store.setPinCalls.count, 1)
    XCTAssertNotNil(store.setPinCalls.first?.pin)
    XCTAssertNotEqual(store.setPinCalls.first?.pin, "b")
  }

  private static func row(_ title: String, pin: String? = nil) -> PopupHistoryRow {
    let item = HistoryItem(contents: [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: Data(title.utf8)
      ),
    ])
    item.title = title
    item.pin = pin
    return PopupHistoryRow(legacyItem: item)
  }

  private func row(_ title: String, pin: String? = nil) -> PopupHistoryRow {
    Self.row(title, pin: pin)
  }
}

private enum ArchiveModeTestError: Error {
  case searchFailed
}

@MainActor
private final class FakeArchiveBrowsingStore: ArchiveBrowsingStore {
  var searchPages: [Int: PopupHistorySearchPage] = [:]
  var searchRequests: [ArchiveSearchRequest] = []
  var searchError: Error?
  var initialPageLimits: [Int] = []
  var materializedRowIDs: [String] = []
  var loadPreview: ((PopupHistoryRow) async throws -> HistoryItem)?
  var deletedRowIDs: [String] = []
  var assignedPinSet = Set<String>()
  var setPinCalls: [(rowID: String, pin: String?)] = []
  var itemsByTitle: [String: HistoryItem] = [:]

  private let initialRows: [PopupHistoryRow]
  private var recentRows: [PopupHistoryRow]

  init(initialRows: [PopupHistoryRow], recentRows: [PopupHistoryRow] = []) {
    self.initialRows = initialRows
    self.recentRows = recentRows
    for row in initialRows + recentRows {
      if let item = row.materializeLegacyItem() {
        itemsByTitle[row.title] = item
      }
    }
  }

  func loadInitialPage(limit: Int, contentFilter: ArchiveContentFilter) throws -> ArchiveModePage {
    initialPageLimits.append(limit)
    let rows = Array(initialRows.prefix(limit))
    return ArchiveModePage(
      rows: rows,
      nextRecentCursor: initialRows.count > limit
        ? .archive(ArchiveRecentPageCursor(lastCopiedAt: "cursor", id: 1))
        : nil
    )
  }

  func loadMoreRecentRows(
    after cursor: PopupHistoryPageCursor, limit: Int, contentFilter: ArchiveContentFilter
  ) throws -> PopupHistoryRecentPage {
    let rows = Array(recentRows.prefix(limit))
    recentRows.removeFirst(min(limit, recentRows.count))
    return PopupHistoryRecentPage(
      rows: rows,
      nextCursor: recentRows.isEmpty
        ? nil
        : .archive(ArchiveRecentPageCursor(lastCopiedAt: "cursor", id: 2))
    )
  }

  func search(_ request: ArchiveSearchRequest) async throws -> PopupHistorySearchPage {
    searchRequests.append(request)
    if let searchError {
      throw searchError
    }
    return searchPages[request.offset] ?? PopupHistorySearchPage(rows: [], nextOffset: nil)
  }

  func materializeForPreview(_ row: PopupHistoryRow) async throws -> HistoryItem {
    materializedRowIDs.append(row.id)
    if let loadPreview { return try await loadPreview(row) }
    return row.materializeLegacyItem()!
  }

  func assignedPins() throws -> Set<String> {
    assignedPinSet
  }

  func delete(_ row: PopupHistoryRow) throws {
    deletedRowIDs.append(row.id)
  }

  func setPin(_ row: PopupHistoryRow, pin: String?) throws {
    setPinCalls.append((row.id, pin))
  }
}

@MainActor
private final class DelayedSearchArchiveBrowsingStore: ArchiveBrowsingStore {
  private var continuations: [String: CheckedContinuation<PopupHistorySearchPage, Error>] = [:]

  func waitForSearch(query: String) async {
    while continuations[query] == nil {
      await Task.yield()
    }
  }

  func finishSearch(query: String, rows: [PopupHistoryRow], nextOffset: Int? = nil) {
    continuations.removeValue(forKey: query)?.resume(
      returning: PopupHistorySearchPage(rows: rows, nextOffset: nextOffset)
    )
  }

  func loadInitialPage(limit: Int, contentFilter: ArchiveContentFilter) throws -> ArchiveModePage {
    ArchiveModePage(rows: [], nextRecentCursor: nil)
  }

  func loadMoreRecentRows(
    after cursor: PopupHistoryPageCursor, limit: Int, contentFilter: ArchiveContentFilter
  ) throws -> PopupHistoryRecentPage {
    PopupHistoryRecentPage(rows: [], nextCursor: nil)
  }

  func search(_ request: ArchiveSearchRequest) async throws -> PopupHistorySearchPage {
    try await withCheckedThrowingContinuation { continuation in
      continuations[request.query] = continuation
    }
  }

  func materializeForPreview(_ row: PopupHistoryRow) async throws -> HistoryItem {
    row.materializeLegacyItem()!
  }

  func assignedPins() throws -> Set<String> { [] }

  func delete(_ row: PopupHistoryRow) throws {}

  func setPin(_ row: PopupHistoryRow, pin: String?) throws {}
}
