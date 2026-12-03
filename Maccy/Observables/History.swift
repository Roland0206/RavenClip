// swiftlint:disable file_length
import AppKit.NSRunningApplication
import Defaults
import Foundation
import Logging
import Observation
import Sauce
import Settings

enum SearchStatus: Equatable {
  static let successVisibilityDuration: Duration = .seconds(2)

  case idle
  case searching
  case succeeded
  case failed
}

@Observable
class History: ItemsContainer { // swiftlint:disable:this type_body_length
  static let shared = History()
  static let recentPagePrefetchDistance = 10
  private static let archiveSessionLogLimit = 256
  private static let fastSearchResultLimit = 24

  let logger = Logger(label: "org.p0deje.Maccy")

  var items: [HistoryItemDecorator] = []
  var pasteStack: PasteStack?

  var pinnedItems: [HistoryItemDecorator] { items.filter(\.isPinned) }
  var unpinnedItems: [HistoryItemDecorator] { items.filter(\.isUnpinned) }
  var firstPinnedItem: HistoryItemDecorator? { items.first(where: \.isPinned) }
  var firstUnpinnedItem: HistoryItemDecorator? { items.first(where: \.isUnpinned) }
  var hasMoreRecentRows: Bool { searchQuery.isEmpty && nextRecentRowsCursor != nil }

  @MainActor
  var availablePins: [String] {
    let assignedPins = (try? popupHistoryStore.assignedPins()) ?? Set(all.compactMap(\.pin))
    return HistoryItem.availablePins(excluding: assignedPins)
  }

  var searchQuery: String = "" {
    didSet {
      let query = searchQuery
      guard query != oldValue else { return }

      cancelPendingSearches()
      displayedSearchQuery = nil

      if query.isEmpty {
        throttler.cancel()
        for item in all where item.attributedTitle != nil {
          item.attributedTitle = nil
        }
        items = all
        updateUnpinnedShortcuts()
        finishSearch(query: query)
      } else {
        scheduleSearch(query: query)
      }
    }
  }
  var searchStatus: SearchStatus = .idle
  var isAwaitingSearchResults: Bool {
    searchStatus == .searching && displayedSearchQuery != searchQuery
  }
  private(set) var textCacheUsage: ArchiveTextCacheUsage?

  @ObservationIgnored
  weak var searchNavigator: NavigationManager?

  var pressedShortcutItem: HistoryItemDecorator? {
    guard !isAwaitingSearchResults, let event = NSApp.currentEvent else {
      return nil
    }

    let modifierFlags = event.modifierFlags
      .intersection(.deviceIndependentFlagsMask)
      .subtracting(.capsLock)

    guard HistoryItemAction(modifierFlags) != .unknown else {
      return nil
    }

    let key = Sauce.shared.key(for: Int(event.keyCode))
    return items.first { $0.shortcuts.contains(where: { $0.key == key }) }
  }

  private let search = Search()
  private let sorter = Sorter()
  private let throttler = Throttler(minimumDelay: 0.2)

  @ObservationIgnored
  private let historyStore: any LegacyHistoryStore

  @ObservationIgnored
  private let popupHistoryStore: any PopupHistoryStore

  var activeArchiveStore: ArchivePopupHistoryStore? { popupHistoryStore as? ArchivePopupHistoryStore }

  @ObservationIgnored
  private var nextRecentRowsCursor: PopupHistoryPageCursor?

  @ObservationIgnored
  private var isLoadingMoreRecentRows = false

  @ObservationIgnored
  private var preferenceObservers: [Task<Void, Never>] = []

  @ObservationIgnored
  private var searchTask: Task<Void, Never>?

  @ObservationIgnored
  private var fastSearchTask: Task<Void, Never>?

  @ObservationIgnored
  private var textCacheWarmTask: Task<Void, Never>?

  @ObservationIgnored
  private var displayedSearchQuery: String?

  @ObservationIgnored
  private var fastSearchRows: [PopupHistoryRow] = []

  @ObservationIgnored
  private var searchStatusResetTask: Task<Void, Never>?

  @ObservationIgnored
  private var cachedPopupRowIDs = Set<String>()

  @ObservationIgnored
  private var popupRowsByMaterializedItemID: [ObjectIdentifier: PopupHistoryRow] = [:]

  @ObservationIgnored
  private var sessionLog: [Int: HistoryItem] = [:]

  @ObservationIgnored
  private var archiveSessionLog: [(changeCount: Int, itemID: Int64)] = []

  // The distinction between `all` and `items` is the following:
  // - `all` stores all history items, even the ones that are currently hidden by a search
  // - `items` stores only visible history items, updated during a search
  @ObservationIgnored
  var all: [HistoryItemDecorator] = []

  init(
    historyStore: any LegacyHistoryStore = SwiftDataHistoryStore(),
    popupHistoryStore: (any PopupHistoryStore)? = nil
  ) {
    self.historyStore = historyStore
    self.popupHistoryStore = popupHistoryStore ??
      ArchiveDatabaseBootstrap.popupHistoryStoreIfEnabled() ??
      SwiftDataPopupHistoryStore(historyStore: historyStore)

    preferenceObservers = [
      Task { [weak self] in
        for await _ in Defaults.updates(.pasteByDefault, initial: false) { self?.updateShortcuts() }
      },
      Task { [weak self] in
        for await _ in Defaults.updates(.sortBy, initial: false) { try? await self?.load() }
      },
      Task { [weak self] in
        for await _ in Defaults.updates(.pinTo, initial: false) { try? await self?.load() }
      },
      Task { [weak self] in
        for await _ in Defaults.updates(.showSpecialSymbols, initial: false) { await self?.updateTitlesForSpecialSymbols() }
      },
      Task { @MainActor [weak self] in
        for await _ in Defaults.updates(
          [.archiveTextCacheMode, .archiveTextCacheCount, .archiveTextCacheAgeValue, .archiveTextCacheAgeUnit],
          initial: false
        ) {
          self?.reloadTextCachePreferences()
        }
      },
      Task { [weak self] in
        for await _ in Defaults.updates(.searchMode, initial: false) { self?.restartActiveSearch() }
      }
    ]
  }

  deinit {
    preferenceObservers.forEach { $0.cancel() }
    textCacheWarmTask?.cancel()
    fastSearchTask?.cancel()
    searchTask?.cancel()
    searchStatusResetTask?.cancel()
  }

  @MainActor
  func load() async throws {
    let page = try popupHistoryStore.loadInitialRows(recentLimit: Defaults[.popupRecentPageSize])
    popupRowsByMaterializedItemID.removeAll()
    all = sorter.sort(decoratePopupRows(page.rows))
    items = all
    cachedPopupRowIDs = Set(page.rows.map(\.id))
    nextRecentRowsCursor = page.nextRecentCursor

    if !(popupHistoryStore is any PopupHistoryWriteStore) {
      limitHistorySize(to: Defaults[.size])
    }

    updateShortcuts()
    refreshTextCache()
    restartActiveSearch()
    // Ensure that panel size is proper *after* loading all items.
    Task {
      AppState.shared.popup.needsResize = true
    }
  }

  @MainActor
  @discardableResult
  func loadMoreRecentRowsIfNeeded(after item: HistoryItemDecorator?) async -> Bool {
    guard shouldLoadMoreRecentRows(after: item) else { return false }
    return await loadMoreRecentRows()
  }

  @MainActor
  @discardableResult
  func loadMoreRecentRows() async -> Bool {
    guard !isLoadingMoreRecentRows,
          searchQuery.isEmpty,
          let cursor = nextRecentRowsCursor else {
      return false
    }

    isLoadingMoreRecentRows = true
    defer { isLoadingMoreRecentRows = false }

    do {
      let page = try popupHistoryStore.loadMoreRecentRows(after: cursor, limit: Defaults[.popupRecentPageSize])
      nextRecentRowsCursor = page.nextCursor
      let newRows = page.rows.filter { cachedPopupRowIDs.insert($0.id).inserted }
      let decorators = decoratePopupRows(newRows)
      appendRecentDecorators(decorators)
      return !decorators.isEmpty
    } catch {
      logger.error("Failed to load more recent rows: \(error.localizedDescription)")
      nextRecentRowsCursor = nil
      return false
    }
  }

  @MainActor
  private func shouldLoadMoreRecentRows(after item: HistoryItemDecorator?) -> Bool {
    guard searchQuery.isEmpty,
          nextRecentRowsCursor != nil,
          let item else {
      return false
    }

    let recentItems = unpinnedItems
    guard let index = recentItems.firstIndex(of: item) else {
      return false
    }

    return index >= max(recentItems.count - Self.recentPagePrefetchDistance, 0)
  }

  @MainActor
  private func decoratePopupRows(_ rows: [PopupHistoryRow]) -> [HistoryItemDecorator] {
    rows.compactMap { row in
      do {
        return try makePopupDecorator(for: row)
      } catch {
        logger.error("Failed to decorate history row \(row.id): \(error.localizedDescription)")
        return nil
      }
    }
  }

  @MainActor
  func makePopupDecorator(for row: PopupHistoryRow) throws -> HistoryItemDecorator {
    let store = popupHistoryStore
    if case .legacy = row.source {
      let item = try store.materialize(row)
      popupRowsByMaterializedItemID[ObjectIdentifier(item)] = row
      return HistoryItemDecorator(item)
    }

    return HistoryItemDecorator(
      row: row,
      materialize: { try store.materialize(row) },
      materializeForPreview: {
        if let archive = store as? ArchivePopupHistoryStore {
          return try await archive.materializeForPreview(row)
        }
        return try store.materialize(row)
      },
      loadArchiveImageData: {
        guard let archive = store as? ArchivePopupHistoryStore else { return nil }
        return try await archive.imageDataForThumbnail(row)
      }
    )
  }

  @MainActor
  private func appendRecentDecorators(_ decorators: [HistoryItemDecorator]) {
    guard !decorators.isEmpty else { return }

    all = sorter.sort(all + decorators)
    items = all

    updateUnpinnedShortcuts()
    AppState.shared.popup.needsResize = true
  }

  @MainActor
  private func limitHistorySize(to maxSize: Int) {
    let unpinned = all.filter(\.isUnpinned)
    if unpinned.count >= maxSize {
      unpinned[maxSize...].forEach(delete)
    }
  }

  @MainActor
  func insertIntoStorage(_ item: HistoryItem) throws {
    guard !(popupHistoryStore is any PopupHistoryWriteStore) else { return }

    logger.info("Inserting item with id '\(item.title)'")
    try historyStore.insert(item)
  }

  @discardableResult
  @MainActor
  func add(_ item: HistoryItem) -> HistoryItemDecorator {
    if let writeStore = popupHistoryStore as? any PopupHistoryWriteStore {
      return addToPopupStore(item, writeStore: writeStore)
    }

    if #available(macOS 15.0, *) {
      try? History.shared.insertIntoStorage(item)
    } else {
      // On macOS 14 the history item needs to be inserted into storage directly after creating it.
      // It was already inserted after creation in Clipboard.swift
    }

    var removedItemIndex: Int?
    if let existingHistoryItem = findSimilarItem(item) {
      if isModified(item) == nil {
        item.contents = existingHistoryItem.contents
      }
      item.firstCopiedAt = existingHistoryItem.firstCopiedAt
      item.numberOfCopies += existingHistoryItem.numberOfCopies
      item.pin = existingHistoryItem.pin
      item.title = existingHistoryItem.title
      if !item.fromMaccy {
        item.application = existingHistoryItem.application
      }
      logger.info("Removing duplicate item '\(item.title)'")
      removedItemIndex = all.firstIndex(where: { $0.item == existingHistoryItem })
      if let removedItemIndex {
        cleanup(all[removedItemIndex])
      }
      try? historyStore.delete(existingHistoryItem)
      if let removedItemIndex {
        all.remove(at: removedItemIndex)
      }
    } else {
      Task {
        Notifier.notify(body: item.title, sound: .write)
      }
    }

    // Remove exceeding items. Do this after the item is added to avoid removing something
    // if a duplicate was found as then the size already stayed the same.
    limitHistorySize(to: Defaults[.size] - 1)

    sessionLog[Clipboard.shared.changeCount] = item

    var itemDecorator: HistoryItemDecorator
    if let pin = item.pin {
      itemDecorator = HistoryItemDecorator(item, shortcuts: KeyShortcut.create(character: pin))
      // Keep pins in the same place.
      if let removedItemIndex {
        all.insert(itemDecorator, at: removedItemIndex)
      }
    } else {
      itemDecorator = HistoryItemDecorator(item)

      let sortedItems = sorter.sort(all.compactMap(\.item) + [item])
      if let index = sortedItems.firstIndex(of: item) {
        all.insert(itemDecorator, at: index)
      }

      items = all
      updateUnpinnedShortcuts()
      AppState.shared.popup.needsResize = true
    }

    return itemDecorator
  }

  @MainActor
  private func addToPopupStore(
    _ item: HistoryItem,
    writeStore: any PopupHistoryWriteStore
  ) -> HistoryItemDecorator {
    do {
      let replacingItemID = item.modified.flatMap { modified in
        archiveSessionLog.last { $0.changeCount == modified }?.itemID
      }
      guard let result = try writeStore.upsert(item, replacingArchiveItemID: replacingItemID),
            case let .archive(itemID) = result.row.source else {
        return HistoryItemDecorator(item)
      }

      let changeCount = Clipboard.shared.changeCount
      archiveSessionLog.removeAll { $0.changeCount == changeCount }
      archiveSessionLog.append((changeCount, itemID))
      if archiveSessionLog.count > Self.archiveSessionLogLimit {
        archiveSessionLog.removeFirst()
      }

      let decorator = try makePopupDecorator(for: result.row)
      let recentLimit = max(1, Defaults[.popupRecentPageSize], all.lazy.filter(\.isUnpinned).count)
      if let existingIndex = all.firstIndex(where: { popupRow(for: $0)?.id == result.row.id }) {
        let existing = all.remove(at: existingIndex)
        cleanup(existing)
        removeCachedRows(for: [existing])
      }
      if result.inserted {
        Task {
          Notifier.notify(body: result.row.title, sound: .write)
        }
      }

      cachedPopupRowIDs.insert(result.row.id)
      insertArchiveDecorator(decorator)
      trimArchiveRecentRows(to: recentLimit)
      if searchQuery.isEmpty {
        items = all
        updateUnpinnedShortcuts()
        AppState.shared.popup.needsResize = true
      }
      refreshTextCache(after: .milliseconds(200))
      restartActiveSearch()
      return decorator
    } catch {
      logger.error("Failed to write archive history item: \(error.localizedDescription)")
      return HistoryItemDecorator(item)
    }
  }

  @MainActor
  private func insertArchiveDecorator(_ decorator: HistoryItemDecorator) {
    let before = sorter.popupOrdering()
    let index = all.firstIndex { before(decorator, $0) } ?? all.endIndex
    all.insert(decorator, at: index)
  }

  @MainActor
  private func trimArchiveRecentRows(to limit: Int) {
    let recent = all.enumerated().compactMap { index, decorator -> (Int, ArchiveRecentPageCursor)? in
      guard decorator.isUnpinned, let cursor = popupRow(for: decorator)?.archiveRecentCursor else { return nil }
      return (index, cursor)
    }
    guard recent.count > limit else { return }

    // Keep the loaded recent window in database order, even when the popup sorts it differently.
    let byRecency = { (lhs: (Int, ArchiveRecentPageCursor), rhs: (Int, ArchiveRecentPageCursor)) in
      self.archiveCursorPrecedes(lhs.1, rhs.1)
    }
    guard let oldest = recent.min(by: byRecency),
          let oldestRetained = recent.lazy.filter({ $0.0 != oldest.0 }).min(by: byRecency)?.1 else { return }
    let evicted = all.remove(at: oldest.0)
    cleanup(evicted)
    removeCachedRows(for: [evicted])

    if case let .archive(current) = nextRecentRowsCursor, archiveCursorPrecedes(oldestRetained, current) {
      return
    }
    nextRecentRowsCursor = .archive(oldestRetained)
  }

  private func archiveCursorPrecedes(_ lhs: ArchiveRecentPageCursor, _ rhs: ArchiveRecentPageCursor) -> Bool {
    (lhs.lastCopiedAt, lhs.id) < (rhs.lastCopiedAt, rhs.id)
  }

  @MainActor
  private func withLogging(_ msg: String, _ block: () throws -> Void) rethrows {
    func dataCounts() -> String {
      let historyItemCount = try? historyStore.countItems()
      let historyContentCount = try? historyStore.countContents()
      return "HistoryItem=\(historyItemCount ?? 0) HistoryItemContent=\(historyContentCount ?? 0)"
    }

    logger.info("\(msg) Before: \(dataCounts())")
    try? block()
    logger.info("\(msg) After: \(dataCounts())")
  }

  @MainActor
  func clear() {
    withLogging("Clearing history") {
      let unpinnedItems = all.filter(\.isUnpinned)
      (unpinnedItems + items.filter(\.isUnpinned)).forEach(cleanup)
      HistoryItemDecorator.purgeImageCache()
      removeCachedRows(for: unpinnedItems)
      all.removeAll(where: \.isUnpinned)
      sessionLog.removeValues { $0.pin == nil }
      // Archive IDs can outlive popup residency; the database ignores tombstoned replacement IDs.
      nextRecentRowsCursor = nil
      items = all

      try? popupHistoryStore.deleteUnpinned()
    }
    refreshTextCache()
    restartActiveSearch()

    Clipboard.shared.clear()
    AppState.shared.popup.close()
    Task {
      AppState.shared.popup.needsResize = true
    }
  }

  @MainActor
  func clearAll() {
    withLogging("Clearing all history") {
      (all + items).forEach(cleanup)
      HistoryItemDecorator.purgeImageCache()
      all.removeAll()
      sessionLog.removeAll()
      archiveSessionLog.removeAll()
      popupRowsByMaterializedItemID.removeAll()
      cachedPopupRowIDs.removeAll()
      nextRecentRowsCursor = nil
      items = all

      try? popupHistoryStore.deleteAll()
    }
    refreshTextCache()
    restartActiveSearch()

    Clipboard.shared.clear()
    AppState.shared.popup.close()
    Task {
      AppState.shared.popup.needsResize = true
    }
  }

  @MainActor
  func delete(_ item: HistoryItemDecorator?) {
    guard let item else { return }

    (all + items).filter { $0.id == item.id }.forEach(cleanup)
    cleanup(item)
    withLogging("Removing history item") {
      if let row = popupRow(for: item) {
        try? popupHistoryStore.delete(row)
        if case let .archive(itemID) = row.source {
          archiveSessionLog.removeAll { $0.itemID == itemID }
        }
      } else if let legacyItem = item.item {
        try? historyStore.delete(legacyItem)
      }
    }

    all.removeAll { $0 == item }
    items.removeAll { $0 == item }
    removeCachedRows(for: [item])
    if let legacyItem = item.item {
      sessionLog.removeValues { $0 == legacyItem }
    }

    updateUnpinnedShortcuts()
    refreshTextCache()
    restartActiveSearch()
    Task {
      AppState.shared.popup.needsResize = true
    }
  }

  @MainActor
  private func cleanup(_ item: HistoryItemDecorator) {
    item.cleanupImages()
  }

  @MainActor
  private func removeCachedRows(for items: [HistoryItemDecorator]) {
    for item in items {
      if let row = popupRow(for: item) { cachedPopupRowIDs.remove(row.id) }
      if let legacyItem = item.item {
        popupRowsByMaterializedItemID.removeValue(forKey: ObjectIdentifier(legacyItem))
      }
    }
  }

  @MainActor
  func select(_ item: HistoryItemDecorator?, flags modifierFlags: NSEvent.ModifierFlags) {
    guard let item, let payload = payloadForCopy(item, flags: modifierFlags) else { return }
    AppState.shared.popup.close()
    Clipboard.shared.copy(payload, removeFormatting: removesFormatting(flags: modifierFlags))
    if modifierFlags.isEmpty ? Defaults[.pasteByDefault] : HistoryItemAction(modifierFlags) != .copy {
      Clipboard.shared.paste()
    }

    Task { searchQuery = "" }
  }

  @MainActor
  func startPasteStack(selection: inout Selection<HistoryItemDecorator>, flags modifierFlags: NSEvent.ModifierFlags) {
    guard AppState.shared.multiSelectionEnabled,
          let item = selection.first,
          let payload = payloadForCopy(item, flags: modifierFlags) else { return }
    PasteStack.initializeIfNeeded()

    let stack = PasteStack(items: selection.items, modifierFlags: modifierFlags)
    pasteStack = stack
    logger.info("Initialising PasteStack with \(stack.items.count) items")
    AppState.shared.popup.close()
    Clipboard.shared.copy(payload, removeFormatting: removesFormatting(flags: modifierFlags))
    if HistoryItemAction(modifierFlags) == .pasteWithoutFormatting {
      Clipboard.shared.paste()
    }

    Task { searchQuery = "" }
  }

  func handlePasteStack() {
    Task { @MainActor in
      guard let stack = pasteStack else { return }
      if !stack.items.isEmpty { stack.items.removeFirst() }
      guard let item = stack.items.first else {
        pasteStack = nil
        return
      }
      guard let payload = payloadForCopy(item, flags: stack.modifierFlags) else {
        // Do not advance to a different payload or paste stale clipboard contents.
        interruptPasteStack()
        return
      }
      Clipboard.shared.copy(payload, removeFormatting: removesFormatting(flags: stack.modifierFlags))
    }
  }

  @MainActor
  private func payloadForCopy(_ item: HistoryItemDecorator, flags: NSEvent.ModifierFlags) -> HistoryItem? {
    guard flags.isEmpty || HistoryItemAction(flags) != .unknown else { return nil }
    do {
      return try item.materializeForAction()
    } catch {
      logger.error("Failed to load clipboard payload for \(item.id): \(error.localizedDescription)")
      return nil
    }
  }

  private func removesFormatting(flags: NSEvent.ModifierFlags) -> Bool {
    flags.isEmpty ? Defaults[.removeFormattingByDefault] : HistoryItemAction(flags) == .pasteWithoutFormatting
  }

  func interruptPasteStack() {
    guard pasteStack != nil else {
      return
    }
    logger.info("Interrupting PasteStack")
    pasteStack = nil
  }

  @MainActor
  func togglePin(_ item: HistoryItemDecorator?) {
    guard let item else { return }

    let pin = item.isUnpinned ? nextAvailablePin() : nil
    if let row = popupRow(for: item) {
      do {
        try popupHistoryStore.setPin(row, pin: pin)
        if let archive = activeArchiveStore {
          refreshArchivePins(try archive.pinnedRows())
          searchQuery = ""
          if pin == nil { AppState.shared.navigator.scrollTarget = item.id }
          return
        }
      } catch {
        logger.error("Failed to update pin for \(row.id): \(error.localizedDescription)")
        return
      }
    }
    item.updatePin(pin)
    if let existing = all.first(where: { $0.id == item.id }) {
      existing.updatePin(pin)
    } else if pin != nil {
      all.append(item)
      cachedPopupRowIDs.insert(item.id)
    }
    all = sorter.sort(all)
    items = all
    refreshTextCache()

    searchQuery = ""
    updateUnpinnedShortcuts()
    if item.isUnpinned {
      AppState.shared.navigator.scrollTarget = item.id
    }
  }

  @MainActor
  func refreshArchivePins(_ rows: [PopupHistoryRow]) {
    let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
    let loadedIDs = Set(all.map(\.id))
    for item in all + items {
      if let row = byID[item.id] {
        if item.popupRow != row { item.updatePinMetadata(from: row) }
      } else if item.isPinned {
        item.updatePin(nil)
      }
    }
    for row in rows where !loadedIDs.contains(row.id) {
      if let decoration = items.first(where: { $0.id == row.id }) ?? (try? makePopupDecorator(for: row)) {
        all.append(decoration)
        cachedPopupRowIDs.insert(row.id)
      }
    }
    all = sorter.sort(all)
    if searchQuery.isEmpty { items = all }
    updateShortcuts()
    refreshTextCache()
    restartActiveSearch()
  }

  @MainActor
  private func popupRow(for item: HistoryItemDecorator) -> PopupHistoryRow? {
    item.popupRow ?? item.item.flatMap { popupRowsByMaterializedItemID[ObjectIdentifier($0)] }
  }

  @MainActor
  private func nextAvailablePin() -> String {
    availablePins.first ?? ""
  }

  @MainActor
  private func findSimilarItem(_ item: HistoryItem) -> HistoryItem? {
    if let candidates = try? historyStore.loadDuplicateCandidates(for: item) {
      // Current duplicate semantics: exact match or stored superset, then modified pasteboard marker fallback.
      return candidates.first(where: { $0 == item || $0.supersedes(item) }) ?? isModified(item)
    }

    return item
  }

  private func isModified(_ item: HistoryItem) -> HistoryItem? {
    if let modified = item.modified, sessionLog.keys.contains(modified) {
      return sessionLog[modified]
    }

    return nil
  }

  @discardableResult
  func cancelSearch() -> Bool {
    guard !searchQuery.isEmpty else { return false }
    searchQuery = ""
    return true
  }

  private func cancelPendingSearches() {
    searchTask?.cancel()
    searchTask = nil
    fastSearchTask?.cancel()
    fastSearchTask = nil
    fastSearchRows = []
  }

  private func restartActiveSearch() {
    guard !searchQuery.isEmpty else { return }
    cancelPendingSearches()
    scheduleSearch(query: searchQuery)
  }

  private func scheduleSearch(query: String) {
    setSearchStatus(.searching)
    let mode = archiveSearchMode
    if mode == .exact || mode == .fuzzy {
      fastSearchTask = Task { @MainActor [weak self] in
        await self?.runFastSearch(query: query, prefix: mode == .fuzzy)
      }
    }
    throttler.throttle { [weak self] in
      self?.searchTask = Task { @MainActor [weak self] in
        await self?.runSearch(query: query)
      }
    }
  }

  @MainActor
  private func runFastSearch(query: String, prefix: Bool) async {
    guard !Task.isCancelled, searchQuery == query,
          let store = popupHistoryStore as? any ArchiveSearchHistoryStore else { return }
    do {
      let rows = try await store.cachedTextSearch(
        query: query, scope: .current, limit: min(Self.fastSearchResultLimit, Defaults[.popupRecentPageSize]), prefix: prefix
      )
      guard !Task.isCancelled, searchQuery == query, !rows.isEmpty else { return }
      fastSearchRows = rows
      showArchiveSearchRows(rows, query: query)
    } catch is CancellationError {
      return
    } catch {
      logger.debug("Fast search unavailable: \(error.localizedDescription)")
    }
  }

  @MainActor
  func refreshTextCache(after delay: Duration = .zero) {
    guard let archive = activeArchiveStore else { return }
    textCacheWarmTask?.cancel()
    let scope = ArchiveTextCacheScope.current
    textCacheWarmTask = Task { @MainActor [weak self] in
      do {
        if delay > .zero { try await Task.sleep(for: delay) }
        let usage = try await archive.warmTextSearchCache(scope: scope)
        guard !Task.isCancelled, scope == .current else { return }
        self?.textCacheUsage = usage
      } catch is CancellationError {
        return
      } catch {
        guard !Task.isCancelled else { return }
        self?.textCacheUsage = nil
        self?.logger.debug("Could not prepare search cache: \(error.localizedDescription)")
      }
    }
  }

  @MainActor
  private func reloadTextCachePreferences() {
    textCacheUsage = nil
    refreshTextCache()
    restartActiveSearch()
  }

  @MainActor
  private func runSearch(query: String) async {
    guard !Task.isCancelled, searchQuery == query else { return }

    guard let archiveSearchStore = popupHistoryStore as? any ArchiveSearchHistoryStore else {
      let results = search.search(string: query, within: all)
      guard !Task.isCancelled, searchQuery == query else { return }
      updateItems(results, query: query)
      finishSearch(query: query)
      return
    }

    do {
      let page = try await archiveSearchStore.search(ArchiveSearchRequest(
        query: query,
        mode: archiveSearchMode,
        limit: Defaults[.popupRecentPageSize]
      ))
      guard !Task.isCancelled, searchQuery == query else { return }

      fastSearchTask?.cancel()
      let rows = Self.mergeSearchRows(fast: fastSearchRows, archive: page.rows, limit: Defaults[.popupRecentPageSize])
      fastSearchRows = []
      showArchiveSearchRows(rows, query: query)
      setSearchStatus(.succeeded)
    } catch is CancellationError {
      return
    } catch {
      guard !Task.isCancelled, searchQuery == query else { return }
      fastSearchTask?.cancel()
      if displayedSearchQuery != query { showArchiveSearchRows([], query: query) }
      fastSearchRows = []
      setSearchStatus(.failed)
      logger.error("Failed to search archive history: \(error.localizedDescription)")
    }
  }

  static func mergeSearchRows(fast: [PopupHistoryRow], archive: [PopupHistoryRow], limit: Int) -> [PopupHistoryRow] {
    // Prefer the archive's more recent metadata when an ID appears in both passes.
    let authoritative = Dictionary(archive.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    var seen = Set<String>()
    let ordered = fast.map { authoritative[$0.id] ?? $0 } + archive
    var rows: [PopupHistoryRow] = []
    for row in ordered {
      guard rows.count < limit else { break }
      if seen.insert(row.id).inserted { rows.append(row) }
    }
    return rows
  }

  @MainActor
  private func showArchiveSearchRows(_ rows: [PopupHistoryRow], query: String) {
    let shouldKeepSelection = displayedSearchQuery == query
    let existing = shouldKeepSelection ? Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) }) : [:]
    items = rows.compactMap { row in
      if let previous = existing[row.id], popupRow(for: previous) == row { return previous }
      let item = try? makePopupDecorator(for: row)
      item?.highlight(query, [])
      return item
    }
    displayedSearchQuery = query
    updateShortcuts()
    if shouldKeepSelection {
      searchNavigator?.reconcileSearchSelection()
    } else {
      searchNavigator?.highlightFirst()
    }
    AppState.shared.popup.needsResize = true
  }

  private var archiveSearchMode: ArchiveSearchMode {
    switch Defaults[.searchMode] {
    case .fuzzy:
      return .fuzzy
    case .regexp:
      return .regexp
    case .mixed:
      return .mixed
    default:
      return .exact
    }
  }

  private func updateItems(_ newItems: [Search.SearchResult], query: String) {
    guard searchQuery == query else { return }

    items = newItems.map { result in
      let item = result.object
      item.highlight(query, result.ranges)

      return item
    }

    updateUnpinnedShortcuts()
  }

  private func finishSearch(query: String) {
    guard searchQuery == query else { return }

    setSearchStatus(query.isEmpty ? .idle : .succeeded)
    if query.isEmpty {
      searchNavigator?.select(item: unpinnedItems.first)
    } else {
      searchNavigator?.highlightFirst()
    }

    AppState.shared.popup.needsResize = true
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

  private func updateShortcuts() {
    for item in pinnedItems {
      if let pin = item.pin {
        item.shortcuts = KeyShortcut.create(character: pin)
      }
    }

    updateUnpinnedShortcuts()
  }

  @MainActor
  private func updateTitlesForSpecialSymbols() {
    for decorator in items where !decorator.hasImage {
      guard let item = decorator.item else { continue }
      let title = item.generateTitle()
      decorator.title = title
      item.title = title
    }
  }

  private func updateUnpinnedShortcuts() {
    let visibleUnpinnedItems = unpinnedItems.filter(\.isVisible)
    for item in visibleUnpinnedItems {
      item.shortcuts = []
    }

    var index = 1
    for item in visibleUnpinnedItems.prefix(9) {
      item.shortcuts = KeyShortcut.create(character: String(index))
      index += 1
    }
  }
}
