import AppKit.NSPasteboard
import Foundation
import SwiftData

struct PopupHistoryRowContent: Equatable {
  let type: String
  let size: Int
  let hasPayload: Bool
  var isJPEGFileURL: Bool? = nil
}

struct PopupHistoryRow: Equatable, Identifiable {
  enum Source: Equatable {
    case legacy(ObjectIdentifier)
    case archive(id: Int64)
  }

  let id: String
  let source: Source
  let originalTitle: String
  var pinTitle: String?
  var title: String { pinTitle ?? originalTitle }
  let applicationBundleIdentifier: String?
  let sourceAppName: String?
  let firstCopiedAt: Date
  let lastCopiedAt: Date
  let numberOfCopies: Int
  var pin: String?
  var pinPosition: Int?
  let archiveRecentCursor: ArchiveRecentPageCursor?
  let contents: [PopupHistoryRowContent]
  private let legacyItem: HistoryItem?

  var isPinned: Bool { pin != nil }
  var isUniversalClipboard: Bool { hasContent(.universalClipboard) }
  var imageContent: PopupHistoryRowContent? {
    contents.first { $0.hasPayload && Self.imageTypes.contains(.init($0.type)) }
  }
  // Handoff also represents an image as a JPEG file URL, with no image UTI.
  var handoffFileURL: PopupHistoryRowContent? {
    guard isUniversalClipboard, ![.html, .rtf, .string].contains(where: hasContent) else { return nil }
    return contents.first { $0.type == NSPasteboard.PasteboardType.fileURL.rawValue && $0.hasPayload }
  }

  var mayHaveHandoffImage: Bool {
    handoffFileURL.map { $0.isJPEGFileURL != false } ?? false
  }

  static let imageTypes: Set<NSPasteboard.PasteboardType> = [.tiff, .png, .jpeg, .heic]

  private func hasContent(_ type: NSPasteboard.PasteboardType) -> Bool {
    contents.contains { $0.type == type.rawValue && $0.hasPayload }
  }

  static func == (lhs: PopupHistoryRow, rhs: PopupHistoryRow) -> Bool {
    lhs.id == rhs.id &&
      lhs.source == rhs.source &&
      lhs.originalTitle == rhs.originalTitle &&
      lhs.pinTitle == rhs.pinTitle &&
      lhs.pinPosition == rhs.pinPosition &&
      lhs.applicationBundleIdentifier == rhs.applicationBundleIdentifier &&
      lhs.sourceAppName == rhs.sourceAppName &&
      lhs.firstCopiedAt == rhs.firstCopiedAt &&
      lhs.lastCopiedAt == rhs.lastCopiedAt &&
      lhs.numberOfCopies == rhs.numberOfCopies &&
      lhs.pin == rhs.pin &&
      lhs.archiveRecentCursor == rhs.archiveRecentCursor &&
      lhs.contents == rhs.contents
  }

  init(legacyItem item: HistoryItem) {
    let objectID = ObjectIdentifier(item)
    id = "legacy-\(objectID)"
    source = .legacy(objectID)
    originalTitle = item.title
    applicationBundleIdentifier = item.application
    sourceAppName = nil
    firstCopiedAt = item.firstCopiedAt
    lastCopiedAt = item.lastCopiedAt
    numberOfCopies = item.numberOfCopies
    pin = item.pin
    archiveRecentCursor = nil
    contents = item.contents.map { content in
      PopupHistoryRowContent(
        type: content.type,
        size: content.value?.count ?? 0,
        hasPayload: content.value != nil
      )
    }
    legacyItem = item
  }

  init(archiveItem item: ArchiveItemSnapshot) {
    id = "archive-\(item.id)"
    source = .archive(id: item.id)
    originalTitle = item.title ?? item.searchTitle ?? item.searchText ?? ""
    pinTitle = item.pinTitle.flatMap { $0.isEmpty ? nil : $0 }
    pinPosition = item.pinPosition
    applicationBundleIdentifier = item.sourceAppBundleIdentifier
    sourceAppName = item.sourceAppName
    firstCopiedAt = popupArchiveDateFormatter.date(from: item.firstSeenAt) ?? .distantPast
    lastCopiedAt = popupArchiveDateFormatter.date(from: item.lastSeenAt) ?? .distantPast
    numberOfCopies = item.changeCount
    pin = item.pinKey ?? (item.pinPosition == nil ? nil : "")
    archiveRecentCursor = ArchiveRecentPageCursor(lastCopiedAt: item.lastSeenAt, id: item.id)
    contents = item.representations.map { representation in
      PopupHistoryRowContent(
        type: representation.type,
        size: representation.size,
        hasPayload: true,
        isJPEGFileURL: representation.isJPEGFileURL
      )
    }
    legacyItem = nil
  }

  func materializeLegacyItem() -> HistoryItem? {
    legacyItem
  }

  func materializeArchiveItem(_ archiveItem: ArchiveItemSnapshot) -> HistoryItem {
    let item = HistoryItem(contents: archiveItem.representations.map { representation in
      HistoryItemContent(type: representation.type, value: representation.value)
    })
    item.application = archiveItem.sourceAppBundleIdentifier
    item.firstCopiedAt = firstCopiedAt
    item.lastCopiedAt = lastCopiedAt
    item.numberOfCopies = archiveItem.changeCount
    item.pin = archiveItem.pinKey ?? (archiveItem.pinPosition == nil ? nil : "")
    item.title = archiveItem.title ?? originalTitle
    return item
  }
}

enum PopupHistoryPageCursor: Equatable {
  case archive(ArchiveRecentPageCursor)
}

struct PopupHistoryRecentPage: Equatable {
  let rows: [PopupHistoryRow]
  let nextCursor: PopupHistoryPageCursor?
}

struct PopupHistorySearchPage: Equatable {
  let rows: [PopupHistoryRow]
  let nextOffset: Int?
}

struct PopupHistoryWriteResult: Equatable {
  let row: PopupHistoryRow
  let inserted: Bool
}

struct PopupHistoryPage: Equatable {
  let pinnedRows: [PopupHistoryRow]
  let recentRows: [PopupHistoryRow]
  let nextRecentCursor: PopupHistoryPageCursor?

  init(
    pinnedRows: [PopupHistoryRow],
    recentRows: [PopupHistoryRow],
    nextRecentCursor: PopupHistoryPageCursor? = nil
  ) {
    self.pinnedRows = pinnedRows
    self.recentRows = recentRows
    self.nextRecentCursor = nextRecentCursor
  }

  var rows: [PopupHistoryRow] { pinnedRows + recentRows }
}

enum PopupHistoryStoreError: Error, Equatable {
  case unsupportedRow(String)
}

@MainActor
protocol PopupHistoryStore {
  func loadInitialRows(recentLimit: Int) throws -> PopupHistoryPage
  func loadMoreRecentRows(after cursor: PopupHistoryPageCursor, limit: Int) throws -> PopupHistoryRecentPage
  func materialize(_ row: PopupHistoryRow) throws -> HistoryItem
  func assignedPins() throws -> Set<String>
  func delete(_ row: PopupHistoryRow) throws
  func deleteUnpinned() throws
  func deleteAll() throws
  func setPin(_ row: PopupHistoryRow, pin: String?) throws
}

@MainActor
protocol ArchiveSearchHistoryStore: PopupHistoryStore {
  func search(_ request: ArchiveSearchRequest) async throws -> PopupHistorySearchPage
  func cachedTextSearch(query: String, scope: ArchiveTextCacheScope, limit: Int, prefix: Bool) async throws -> [PopupHistoryRow]
  func materializeSearchRows(_ rows: [PopupHistoryRow]) async throws -> [(PopupHistoryRow, HistoryItem)]
}

extension ArchiveSearchHistoryStore {
  func cachedTextSearch(query: String, scope: ArchiveTextCacheScope, limit: Int, prefix: Bool) async throws -> [PopupHistoryRow] {
    []
  }

  func materializeSearchRows(_ rows: [PopupHistoryRow]) async throws -> [(PopupHistoryRow, HistoryItem)] {
    var results: [(PopupHistoryRow, HistoryItem)] = []
    for row in rows {
      try Task.checkCancellation()
      if let item = try? materialize(row) { results.append((row, item)) }
      await Task.yield()
    }
    return results
  }
}

@MainActor
protocol PopupHistoryWriteStore {
  func upsert(_ item: HistoryItem, replacingArchiveItemID: Int64?) throws -> PopupHistoryWriteResult?
}

@MainActor
protocol LegacyHistoryStore {
  func loadAll() throws -> [HistoryItem]
  func assignedPins() throws -> Set<String>
  // Returns stored items that may duplicate item. Excludes item itself even if already inserted.
  func loadDuplicateCandidates(for item: HistoryItem) throws -> [HistoryItem]
  func insert(_ item: HistoryItem) throws
  func delete(_ item: HistoryItem) throws
  func deleteUnpinned() throws
  func deleteAll() throws
  func countItems() throws -> Int
  func countContents() throws -> Int
}

struct SwiftDataPopupHistoryStore: PopupHistoryStore {
  nonisolated(unsafe) private let historyStore: any LegacyHistoryStore

  nonisolated init(historyStore: any LegacyHistoryStore = SwiftDataHistoryStore()) {
    self.historyStore = historyStore
  }

  @MainActor
  func loadInitialRows(recentLimit _: Int) throws -> PopupHistoryPage {
    let rows = try historyStore.loadAll().map { PopupHistoryRow(legacyItem: $0) }
    return PopupHistoryPage(
      pinnedRows: rows.filter(\.isPinned),
      recentRows: rows.filter { !$0.isPinned }
    )
  }

  @MainActor
  func loadMoreRecentRows(after _: PopupHistoryPageCursor, limit _: Int) throws -> PopupHistoryRecentPage {
    PopupHistoryRecentPage(rows: [], nextCursor: nil)
  }

  @MainActor
  func materialize(_ row: PopupHistoryRow) throws -> HistoryItem {
    guard case .legacy = row.source,
          let item = row.materializeLegacyItem() else {
      throw PopupHistoryStoreError.unsupportedRow(row.id)
    }

    return item
  }

  @MainActor
  func assignedPins() throws -> Set<String> {
    try historyStore.assignedPins()
  }

  @MainActor
  func delete(_ row: PopupHistoryRow) throws {
    guard case .legacy = row.source,
          let item = row.materializeLegacyItem() else {
      throw PopupHistoryStoreError.unsupportedRow(row.id)
    }

    try historyStore.delete(item)
  }

  @MainActor
  func deleteUnpinned() throws {
    try historyStore.deleteUnpinned()
  }

  @MainActor
  func deleteAll() throws {
    try historyStore.deleteAll()
  }

  @MainActor
  func setPin(_ row: PopupHistoryRow, pin: String?) throws {
    guard case .legacy = row.source,
          let item = row.materializeLegacyItem() else {
      throw PopupHistoryStoreError.unsupportedRow(row.id)
    }

    item.pin = pin
  }
}

struct ArchivePopupHistoryStore: PopupHistoryStore, ArchiveSearchHistoryStore, PopupHistoryWriteStore {
  nonisolated(unsafe) private let database: ArchiveDatabase

  nonisolated init(database: ArchiveDatabase) {
    self.database = database
  }

  nonisolated func storageUsage() async throws -> ArchiveStorageUsage {
    try await database.storageUsage()
  }

  nonisolated func warmTextSearchCache(scope: ArchiveTextCacheScope) async throws -> ArchiveTextCacheUsage {
    try await database.warmTextSearchCache(scope: scope)
  }

  @MainActor
  func cachedTextSearch(query: String, scope: ArchiveTextCacheScope, limit: Int, prefix: Bool) async throws -> [PopupHistoryRow] {
    try await database.cachedTextSearch(query: query, scope: scope, limit: limit, prefix: prefix)
      .map { PopupHistoryRow(archiveItem: $0) }
  }

  @MainActor
  func loadInitialRows(recentLimit: Int) throws -> PopupHistoryPage {
    try loadInitialRows(recentLimit: recentLimit, contentFilter: .all)
  }

  @MainActor
  private func loadInitialRows(recentLimit: Int, contentFilter: ArchiveContentFilter) throws -> PopupHistoryPage {
    let pinnedRows = try database.pinnedItems(contentFilter: contentFilter).map { PopupHistoryRow(archiveItem: $0) }
    let recentPage = try database.firstRecentPage(limit: recentLimit, contentFilter: contentFilter)
    let recentRows = recentPage.items.map { PopupHistoryRow(archiveItem: $0) }
    return PopupHistoryPage(
      pinnedRows: pinnedRows,
      recentRows: recentRows,
      nextRecentCursor: recentPage.nextCursor.map(PopupHistoryPageCursor.archive)
    )
  }

  @MainActor
  func loadMoreRecentRows(after cursor: PopupHistoryPageCursor, limit: Int) throws -> PopupHistoryRecentPage {
    try loadMoreRecentRows(after: cursor, limit: limit, contentFilter: .all)
  }

  @MainActor
  func loadMoreRecentRows(
    after cursor: PopupHistoryPageCursor, limit: Int, contentFilter: ArchiveContentFilter
  ) throws -> PopupHistoryRecentPage {
    guard case let .archive(archiveCursor) = cursor else {
      throw PopupHistoryStoreError.unsupportedRow("cursor")
    }

    let page = try database.recentPage(after: archiveCursor, limit: limit, contentFilter: contentFilter)
    return PopupHistoryRecentPage(
      rows: page.items.map { PopupHistoryRow(archiveItem: $0) },
      nextCursor: page.nextCursor.map(PopupHistoryPageCursor.archive)
    )
  }

  @MainActor
  func materialize(_ row: PopupHistoryRow) throws -> HistoryItem {
    guard case let .archive(id) = row.source,
          let item = try database.item(id: id) else {
      throw PopupHistoryStoreError.unsupportedRow(row.id)
    }

    return PopupHistoryRow(archiveItem: item).materializeArchiveItem(item)
  }

  @MainActor
  func imageDataForThumbnail(_ row: PopupHistoryRow) async throws -> Data? {
    guard case let .archive(id) = row.source else { throw PopupHistoryStoreError.unsupportedRow(row.id) }
    guard let type = row.imageContent?.type ?? (row.mayHaveHandoffImage ? NSPasteboard.PasteboardType.fileURL.rawValue : nil)
    else { return nil }
    return try await database.imageDataForThumbnail(itemID: id, type: type)
  }

  @MainActor
  func search(_ request: ArchiveSearchRequest) async throws -> PopupHistorySearchPage {
    try Task.checkCancellation()
    let page = try await database.searchAsync(request)
    try Task.checkCancellation()

    return PopupHistorySearchPage(
      rows: page.items.map { PopupHistoryRow(archiveItem: $0) },
      nextOffset: page.nextOffset
    )
  }

  @MainActor
  func materializeSearchRows(_ rows: [PopupHistoryRow]) async throws -> [(PopupHistoryRow, HistoryItem)] {
    let ids = rows.compactMap { row -> Int64? in
      guard case let .archive(id) = row.source else { return nil }
      return id
    }
    let snapshots = try await database.searchResultItems(ids: ids)
    let byID = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.id, $0) })
    var results: [(PopupHistoryRow, HistoryItem)] = []
    for row in rows {
      try Task.checkCancellation()
      if case let .archive(id) = row.source, let snapshot = byID[id] {
        results.append((row, PopupHistoryRow(archiveItem: snapshot).materializeArchiveItem(snapshot)))
      }
      await Task.yield()
    }
    return results
  }

  @MainActor
  func upsert(_ item: HistoryItem, replacingArchiveItemID: Int64?) throws -> PopupHistoryWriteResult? {
    guard let result = try database.upsertLiveHistoryItem(item, replacingItemID: replacingArchiveItemID) else {
      return nil
    }

    return PopupHistoryWriteResult(
      row: PopupHistoryRow(archiveItem: result.item),
      inserted: result.inserted
    )
  }

  @MainActor
  func assignedPins() throws -> Set<String> {
    try database.assignedPins()
  }

  @MainActor
  func delete(_ row: PopupHistoryRow) throws {
    guard case let .archive(id) = row.source else {
      throw PopupHistoryStoreError.unsupportedRow(row.id)
    }

    try database.softDeleteItem(id: id)
  }

  @MainActor
  func deleteUnpinned() throws {
    try database.softDeleteUnpinnedItems()
  }

  @MainActor
  func deleteAll() throws {
    try database.softDeleteAllItems()
  }

  @MainActor
  func setPin(_ row: PopupHistoryRow, pin: String?) throws {
    guard case let .archive(id) = row.source else {
      throw PopupHistoryStoreError.unsupportedRow(row.id)
    }

    try database.setPin(itemID: id, pin: pin, title: row.pinTitle)
  }

  func pinnedRows() throws -> [PopupHistoryRow] {
    try database.pinnedItems().map(PopupHistoryRow.init(archiveItem:))
  }

  func editPin(_ row: PopupHistoryRow, shortcut: String, alias: String) throws {
    guard case let .archive(id) = row.source else { throw PopupHistoryStoreError.unsupportedRow(row.id) }
    let title = String(alias.trimmingCharacters(in: .whitespacesAndNewlines).prefix(250))
    try database.editPin(itemID: id, shortcut: shortcut, alias: title.isEmpty ? nil : title)
  }

  func reorderPins(_ rows: [PopupHistoryRow]) throws {
    let ids = try rows.map { row -> Int64 in
      guard case let .archive(id) = row.source else { throw PopupHistoryStoreError.unsupportedRow(row.id) }
      return id
    }
    try database.reorderPins(itemIDs: ids)
  }
}

extension ArchivePopupHistoryStore: ArchiveBrowsingStore {
  func loadInitialPage(limit: Int, contentFilter: ArchiveContentFilter) throws -> ArchiveModePage {
    let page = try loadInitialRows(recentLimit: limit, contentFilter: contentFilter)
    return ArchiveModePage(rows: page.pinnedRows + page.recentRows, nextRecentCursor: page.nextRecentCursor)
  }

  func materializeForPreview(_ row: PopupHistoryRow) async throws -> HistoryItem {
    guard let item = try await materializeSearchRows([row]).first?.1 else {
      throw PopupHistoryStoreError.unsupportedRow(row.id)
    }
    return item
  }
}

struct SwiftDataHistoryStore: LegacyHistoryStore {
  nonisolated init() {}

  @MainActor
  func loadAll() throws -> [HistoryItem] {
    try Storage.shared.context.fetch(FetchDescriptor<HistoryItem>())
  }

  @MainActor
  func assignedPins() throws -> Set<String> {
    let descriptor = FetchDescriptor<HistoryItem>(
      predicate: #Predicate { $0.pin != nil }
    )
    return Set(try Storage.shared.context.fetch(descriptor).compactMap(\.pin))
  }

  @MainActor
  func loadDuplicateCandidates(for item: HistoryItem) throws -> [HistoryItem] {
    // Current semantics compare against existing rows in memory. Future stores can narrow this set.
    try loadAll().filter { $0 !== item }
  }

  @MainActor
  func insert(_ item: HistoryItem) throws {
    Storage.shared.context.insert(item)
    Storage.shared.context.processPendingChanges()
    try? Storage.shared.context.save()
  }

  @MainActor
  func delete(_ item: HistoryItem) throws {
    Storage.shared.context.delete(item)
    Storage.shared.context.processPendingChanges()
    try? Storage.shared.context.save()
  }

  @MainActor
  func deleteUnpinned() throws {
    Storage.shared.context.processPendingChanges()
    try? Storage.shared.context.transaction {
      try? Storage.shared.context.delete(
        model: HistoryItem.self,
        where: #Predicate { $0.pin == nil }
      )
      try? Storage.shared.context.delete(
        model: HistoryItemContent.self,
        where: #Predicate { $0.item?.pin == nil }
      )
    }
    Storage.shared.context.processPendingChanges()
    try? Storage.shared.context.save()
  }

  @MainActor
  func deleteAll() throws {
    Storage.shared.context.processPendingChanges()
    // A batch delete only sees saved rows. Pending captures must not survive Clear All.
    try Storage.shared.context.save()
    try Storage.shared.context.delete(model: HistoryItem.self)
    Storage.shared.context.processPendingChanges()
    try Storage.shared.context.save()
  }

  @MainActor
  func countItems() throws -> Int {
    try Storage.shared.context.fetchCount(FetchDescriptor<HistoryItem>())
  }

  @MainActor
  func countContents() throws -> Int {
    try Storage.shared.context.fetchCount(FetchDescriptor<HistoryItemContent>())
  }
}

private let popupArchiveDateFormatter: ISO8601DateFormatter = {
  let formatter = ISO8601DateFormatter()
  formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  formatter.timeZone = TimeZone(secondsFromGMT: 0)
  return formatter
}()

@MainActor
class Storage {
  static let shared = Storage()

  var container: ModelContainer
  var context: ModelContext { container.mainContext }
  var size: String {
    guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).allValues.first?.value as? Int64, size > 1 else {
      return ""
    }

    return ByteCountFormatter().string(fromByteCount: size)
  }

  private let url = URL.applicationSupportDirectory.appending(path: "Maccy/Storage.sqlite")

  init() {
    var config = ModelConfiguration(url: url)

    #if DEBUG
    if CommandLine.arguments.contains("enable-testing") {
      config = ModelConfiguration(isStoredInMemoryOnly: true)
    }
    #endif

    do {
      container = try ModelContainer(for: HistoryItem.self, configurations: config)
    } catch let error {
      fatalError("Cannot load database: \(error.localizedDescription).")
    }
  }
}
