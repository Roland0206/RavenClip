import AppKit
import Foundation
import Observation

struct ArchiveModePage: Equatable {
  let rows: [PopupHistoryRow]
  let nextRecentCursor: PopupHistoryPageCursor?
}

@MainActor
protocol ArchiveBrowsingStore {
  func loadInitialPage(limit: Int) throws -> ArchiveModePage
  func loadMoreRecentRows(after cursor: PopupHistoryPageCursor, limit: Int) throws -> PopupHistoryRecentPage
  func search(_ request: ArchiveSearchRequest) async throws -> PopupHistorySearchPage
  func materialize(_ row: PopupHistoryRow) throws -> HistoryItem
  func assignedPins() throws -> Set<String>
  func delete(_ row: PopupHistoryRow) throws
  func setPin(_ row: PopupHistoryRow, pin: String?) throws
}

extension ArchivePopupHistoryStore: ArchiveBrowsingStore {
  func loadInitialPage(limit: Int) throws -> ArchiveModePage {
    let page = try loadInitialRows(recentLimit: limit)
    return ArchiveModePage(
      rows: page.pinnedRows + page.recentRows,
      nextRecentCursor: page.nextRecentCursor
    )
  }
}

@MainActor
@Observable
final class ArchiveModeViewModel {
  enum State: Equatable {
    case idle
    case loading
    case loaded
    case empty
    case failed(String)
  }

  var query = "" {
    didSet {
      cancelSearch()
      searchRevision = UUID()
      nextSearchOffset = nil
      setSearchStatus(isSearching ? .searching : .idle)
    }
  }
  var searchStatus: SearchStatus = .idle
  private(set) var searchRevision = UUID()
  var rows: [PopupHistoryRow] = []
  var selectedRowID: String? {
    didSet {
      guard selectedRowID != oldValue else { return }
      selectedItem = nil
      selectedPreviewRowID = nil
    }
  }
  var selectedItem: HistoryItemDecorator?
  var state: State = .idle
  var isLoadingNextPage = false
  var isLoadingPreview = false

  var hasMore: Bool {
    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return nextRecentCursor != nil
    }
    return nextSearchOffset != nil
  }

  var selectedRow: PopupHistoryRow? {
    guard let selectedRowID else { return nil }
    return rows.first { $0.id == selectedRowID }
  }

  var canActOnSelection: Bool {
    selectedRow != nil && !isLoadingPreview
  }

  var isSearching: Bool {
    !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var modeTitle: String {
    isSearching ? "Search results" : "Recent archive"
  }

  var emptyStateTitle: String {
    isSearching ? "No matches" : "Archive is empty"
  }

  var emptyStateDescription: String {
    isSearching ? "Try another search term." : "Copied items will appear here when archive storage is enabled."
  }

  @ObservationIgnored private let store: (any ArchiveBrowsingStore)?
  @ObservationIgnored private let pageSize: Int
  @ObservationIgnored private var nextRecentCursor: PopupHistoryPageCursor?
  @ObservationIgnored private var nextSearchOffset: Int?
  @ObservationIgnored private var selectedPreviewRowID: String?
  @ObservationIgnored private var searchStatusResetTask: Task<Void, Never>?
  @ObservationIgnored private var pageLoadTask: Task<Void, Never>?
  @ObservationIgnored private var pageLoadID = UUID()

  init(
    store: (any ArchiveBrowsingStore)? = ArchiveDatabaseBootstrap.archiveBrowsingStoreIfEnabled(),
    pageSize: Int = 50
  ) {
    self.store = store
    self.pageSize = pageSize
  }

}

extension ArchiveModeViewModel {
  func loadFirstPage() async {
    await loadPage(isNextPage: false)
  }

  func loadNextPage() async {
    guard hasMore, !isLoadingNextPage, state != .loading else { return }
    await loadPage(isNextPage: true)
  }

  @discardableResult
  func cancelSearch() -> Bool {
    guard searchStatus == .searching || state == .loading || isLoadingNextPage else { return false }
    pageLoadTask?.cancel()
    pageLoadTask = nil
    pageLoadID = UUID()
    searchRevision = UUID()
    isLoadingNextPage = false
    state = rows.isEmpty ? .idle : .loaded
    setSearchStatus(.idle)
    return true
  }

  func moveSelection(by offset: Int) {
    guard !rows.isEmpty else { return }
    let index = rows.firstIndex { $0.id == selectedRowID } ?? (offset > 0 ? -1 : rows.count)
    selectedRowID = rows[min(max(index + offset, 0), rows.count - 1)].id
  }

  private func loadPage(isNextPage: Bool) async {
    guard !Task.isCancelled else { return }
    pageLoadTask?.cancel()
    let loadID = UUID()
    pageLoadID = loadID
    let task = Task { await performPageLoad(isNextPage: isNextPage, loadID: loadID) }
    pageLoadTask = task
    await withTaskCancellationHandler {
      await task.value
    } onCancel: {
      task.cancel()
    }
    if pageLoadID == loadID { pageLoadTask = nil }
  }

  private func performPageLoad(isNextPage: Bool, loadID: UUID) async {
    guard !Task.isCancelled else { return }
    let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let store else {
      rows = []
      selectedRowID = nil
      selectedItem = nil
      nextRecentCursor = nil
      nextSearchOffset = nil
      state = .failed("Archive database is disabled.")
      setSearchStatus(trimmedQuery.isEmpty ? .idle : .failed)
      return
    }

    if isNextPage {
      isLoadingNextPage = true
    } else {
      state = .loading
    }
    setSearchStatus(trimmedQuery.isEmpty ? .idle : .searching)
    defer {
      if pageLoadID == loadID { isLoadingNextPage = false }
    }

    do {
      try await fetchPage(query: trimmedQuery, isNextPage: isNextPage, store: store)
      try Task.checkCancellation()
      guard pageLoadID == loadID else { return }
      selectFirstRowIfNeeded()
      state = rows.isEmpty ? .empty : .loaded
      setSearchStatus(trimmedQuery.isEmpty ? .idle : .succeeded)
    } catch {
      guard !Task.isCancelled, pageLoadID == loadID else { return }
      state = .failed(error.localizedDescription)
      setSearchStatus(trimmedQuery.isEmpty ? .idle : .failed)
    }
  }

  func loadSelectedPreview() async {
    guard let row = selectedRow, let store else {
      selectedItem = nil
      return
    }

    isLoadingPreview = true
    defer { isLoadingPreview = false }

    do {
      try Task.checkCancellation()
      let item = try store.materialize(row)
      try Task.checkCancellation()
      guard selectedRow?.id == row.id else { return }
      selectedPreviewRowID = row.id
      selectedItem = HistoryItemDecorator(item)
    } catch is CancellationError {
      return
    } catch {
      state = .failed(error.localizedDescription)
    }
  }

  func copySelected(paste: Bool = false) async {
    guard let item = try? materializedSelectedItem() else { return }
    Clipboard.shared.copy(item)
    if paste {
      Clipboard.shared.paste()
    }
  }

  func deleteSelected() async {
    guard let row = selectedRow, let store else { return }

    do {
      try store.delete(row)
      remove(row: row)
    } catch {
      state = .failed(error.localizedDescription)
    }
  }

  func togglePinSelected() async {
    guard let row = selectedRow, let store else { return }

    do {
      try store.setPin(row, pin: nextPin(for: row, store: store))
      await loadFirstPage()
    } catch {
      state = .failed(error.localizedDescription)
    }
  }

  private func setSearchStatus(_ status: SearchStatus) {
    searchStatusResetTask?.cancel()
    searchStatus = status
    guard status == .succeeded else { return }

    searchStatusResetTask = Task { [weak self] in
      do {
        try await Task.sleep(for: SearchStatus.successVisibilityDuration)
      } catch {
        return
      }
      guard !Task.isCancelled, self?.searchStatus == .succeeded else { return }
      self?.searchStatus = .idle
    }
  }

  private func fetchPage(query: String, isNextPage: Bool, store: any ArchiveBrowsingStore) async throws {
    switch (query.isEmpty, isNextPage) {
    case (true, false):
      try loadInitialRecentPage(store: store)
    case (true, true):
      try loadNextRecentPage(store: store)
    case (false, false):
      try await loadInitialSearchPage(query: query, store: store)
    case (false, true):
      try await loadNextSearchPage(query: query, store: store)
    }
  }

  private func loadInitialRecentPage(store: any ArchiveBrowsingStore) throws {
    let page = try store.loadInitialPage(limit: pageSize)
    rows = page.rows
    nextRecentCursor = page.nextRecentCursor
    nextSearchOffset = nil
  }

  private func loadInitialSearchPage(query: String, store: any ArchiveBrowsingStore) async throws {
    let page = try await store.search(searchRequest(query: query, offset: 0))
    try Task.checkCancellation()
    guard self.query.trimmingCharacters(in: .whitespacesAndNewlines) == query else {
      throw CancellationError()
    }

    rows = page.rows
    nextRecentCursor = nil
    nextSearchOffset = page.nextOffset
  }

  private func loadNextRecentPage(store: any ArchiveBrowsingStore) throws {
    guard let nextRecentCursor else { return }
    let page = try store.loadMoreRecentRows(after: nextRecentCursor, limit: pageSize)
    appendRows(page.rows)
    self.nextRecentCursor = page.nextCursor
  }

  private func loadNextSearchPage(query: String, store: any ArchiveBrowsingStore) async throws {
    guard let nextSearchOffset else { return }
    let page = try await store.search(searchRequest(query: query, offset: nextSearchOffset))
    try Task.checkCancellation()
    guard self.query.trimmingCharacters(in: .whitespacesAndNewlines) == query else {
      throw CancellationError()
    }

    appendRows(page.rows)
    self.nextSearchOffset = page.nextOffset
  }

  private func searchRequest(query: String, offset: Int) -> ArchiveSearchRequest {
    ArchiveSearchRequest(query: query, mode: .mixed, limit: pageSize, offset: offset)
  }

  private func appendRows(_ newRows: [PopupHistoryRow]) {
    let existingIDs = Set(rows.map(\.id))
    rows += newRows.filter { !existingIDs.contains($0.id) }
  }

  private func selectFirstRowIfNeeded() {
    if selectedRow == nil {
      selectedRowID = rows.first?.id
    }
  }

  private func materializedSelectedItem() throws -> HistoryItem? {
    guard let row = selectedRow, let store else { return nil }
    if let selectedItem, selectedPreviewRowID == row.id {
      return selectedItem.item
    }
    return try store.materialize(row)
  }

  private func remove(row: PopupHistoryRow) {
    rows.removeAll { $0.id == row.id }
    if selectedRowID == row.id {
      selectedRowID = rows.first?.id
      selectedItem = nil
    }
    state = rows.isEmpty ? .empty : .loaded
  }

  private func nextPin(for row: PopupHistoryRow, store: any ArchiveBrowsingStore) throws -> String? {
    guard row.pin == nil else { return nil }
    return HistoryItem.availablePins(excluding: try store.assignedPins()).first ?? ""
  }
}
