import AppKit
import Defaults
import Foundation
import Observation

struct ArchiveModePage: Equatable {
  let rows: [PopupHistoryRow]
  let nextRecentCursor: PopupHistoryPageCursor?
}

@MainActor
protocol ArchiveBrowsingStore {
  func loadInitialPage(limit: Int, contentFilter: ArchiveContentFilter) throws -> ArchiveModePage
  func loadMoreRecentRows(
    after cursor: PopupHistoryPageCursor, limit: Int, contentFilter: ArchiveContentFilter
  ) throws -> PopupHistoryRecentPage
  func search(_ request: ArchiveSearchRequest) async throws -> PopupHistorySearchPage
  func materializeForPreview(_ row: PopupHistoryRow) async throws -> HistoryItem
  func assignedPins() throws -> Set<String>
  func delete(_ row: PopupHistoryRow) throws
  func setPin(_ row: PopupHistoryRow, pin: String?) throws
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

  struct SearchInputs: Equatable {
    let query: String
    let contentFilter: ArchiveContentFilter
  }

  var query = "" {
    didSet {
      guard query != oldValue else { return }
      invalidatePageRequests()
    }
  }
  var contentFilter: ArchiveContentFilter = .all {
    didSet {
      guard contentFilter != oldValue else { return }
      invalidatePageRequests()
      rows = []
      selectedRowID = nil
      state = .loading
    }
  }
  var searchInputs: SearchInputs { SearchInputs(query: query, contentFilter: contentFilter) }
  var searchStatus: SearchStatus = .idle
  private(set) var searchRevision = UUID()
  var rows: [PopupHistoryRow] = []
  var selectedRowID: String? {
    didSet {
      guard selectedRowID != oldValue else { return }
      previewLoadTask?.cancel()
      previewLoadID = UUID()
      selectionRevision = UUID()
      previewLoadTask = nil
      isLoadingPreview = false
      previewError = nil
      selectedItem = nil
    }
  }
  var selectedItem: HistoryItemDecorator?
  var state: State = .idle
  var isLoadingNextPage = false
  var isLoadingPreview = false
  private(set) var previewError: String?
  private(set) var isPerformingAction = false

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
    selectedRow != nil && !isPerformingAction
  }

  var isSearching: Bool {
    !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var modeTitle: String {
    isSearching ? "Search results" : "Archived items"
  }

  var emptyStateTitle: String {
    if isSearching { return "No matches" }
    return contentFilter == .all ? "Archive is empty" : "No items of this type"
  }

  var emptyStateDescription: String {
    if isSearching { return "Try another search term or item type." }
    return contentFilter == .all ? "Copied items will appear here." : "Try another item type."
  }

  @ObservationIgnored private let store: (any ArchiveBrowsingStore)?
  @ObservationIgnored private let pageSize: Int
  @ObservationIgnored private let pasteTarget: @MainActor () -> NSRunningApplication?
  @ObservationIgnored private let onPinsChanged: @MainActor ([PopupHistoryRow]) -> Void
  var archivePinStore: ArchivePopupHistoryStore? { store as? ArchivePopupHistoryStore }
  private var nextRecentCursor: PopupHistoryPageCursor?
  private var nextSearchOffset: Int?
  @ObservationIgnored private var previewLoadTask: Task<Void, Never>?
  @ObservationIgnored private var previewLoadID = UUID()
  @ObservationIgnored private var selectionRevision = UUID()
  @ObservationIgnored private var searchStatusResetTask: Task<Void, Never>?
  @ObservationIgnored private var pageLoadTask: Task<Void, Never>?
  @ObservationIgnored private var pageLoadID = UUID()

  init(
    store: (any ArchiveBrowsingStore)? = ArchiveDatabaseBootstrap.archiveBrowsingStoreIfEnabled(),
    pageSize: Int = 50,
    pasteTarget: @escaping @MainActor () -> NSRunningApplication? = { nil },
    onPinsChanged: @escaping @MainActor ([PopupHistoryRow]) -> Void = { _ in }
  ) {
    self.store = store
    self.pageSize = pageSize
    self.pasteTarget = pasteTarget
    self.onPinsChanged = onPinsChanged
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

  private func invalidatePageRequests() {
    cancelSearch()
    searchRevision = UUID()
    nextRecentCursor = nil
    nextSearchOffset = nil
    setSearchStatus(isSearching ? .searching : .idle)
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
    guard let row = selectedRow, let store, !Task.isCancelled else { return }
    previewLoadTask?.cancel()
    let loadID = UUID()
    previewLoadID = loadID
    isLoadingPreview = true
    previewError = nil

    let task = Task {
      defer {
        if previewLoadID == loadID { isLoadingPreview = false }
      }
      do {
        try Task.checkCancellation()
        let item = try await store.materializeForPreview(row)
        try Task.checkCancellation()
        guard previewLoadID == loadID else { return }
        selectedItem = HistoryItemDecorator(item)
      } catch {
        guard !Task.isCancelled, previewLoadID == loadID else { return }
        previewError = error.localizedDescription
      }
    }
    previewLoadTask = task
    await withTaskCancellationHandler {
      await task.value
    } onCancel: {
      task.cancel()
    }
    if previewLoadID == loadID { previewLoadTask = nil }
  }

  func performPrimaryAction() async {
    await copySelected(paste: Defaults[.pasteByDefault], removeFormatting: Defaults[.removeFormattingByDefault])
  }

  func copySelected(paste: Bool = false, removeFormatting: Bool = false) async {
    guard canActOnSelection, let row = selectedRow, let store else { return }
    isPerformingAction = true
    defer { isPerformingAction = false }
    let revision = selectionRevision
    let target = paste ? pasteTarget() : nil

    do {
      let item: HistoryItem
      if let previewItem = selectedItem?.item {
        item = previewItem
      } else {
        item = try await store.materializeForPreview(row)
      }
      try Task.checkCancellation()
      guard selectionRevision == revision else { return }
      Clipboard.shared.copy(item, removeFormatting: removeFormatting)
      if paste { await Clipboard.shared.paste(to: target) }
    } catch {
      guard !Task.isCancelled, selectionRevision == revision else { return }
      previewError = error.localizedDescription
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
      if let archivePinStore { onPinsChanged(try archivePinStore.pinnedRows()) }
      await loadFirstPage()
    } catch {
      state = .failed(error.localizedDescription)
    }
  }

  func pinEditorDidSave(_ rows: [PopupHistoryRow]) async {
    onPinsChanged(rows)
    await loadFirstPage()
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
    let page = try store.loadInitialPage(limit: pageSize, contentFilter: contentFilter)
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
    let page = try store.loadMoreRecentRows(after: nextRecentCursor, limit: pageSize, contentFilter: contentFilter)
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
    ArchiveSearchRequest(query: query, mode: .mixed, limit: pageSize, offset: offset, contentFilter: contentFilter)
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
