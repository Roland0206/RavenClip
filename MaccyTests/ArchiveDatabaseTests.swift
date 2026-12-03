import AppKit
import CoreData
import Defaults
import Foundation
import GRDB
import XCTest
@testable import Maccy

final class ArchiveDatabaseTests: XCTestCase {
  private var tempDirectory: URL!
  private let savedEnabledPasteboardTypes = Defaults[.enabledPasteboardTypes]
  private let savedIgnoreAllAppsExceptListed = Defaults[.ignoreAllAppsExceptListed]
  private let savedIgnoredApps = Defaults[.ignoredApps]
  private let savedIgnoredPasteboardTypes = Defaults[.ignoredPasteboardTypes]
  private let savedIgnoreRegexp = Defaults[.ignoreRegexp]

  override func setUpWithError() throws {
    try super.setUpWithError()
    tempDirectory = FileManager.default.temporaryDirectory
      .appending(path: "MaccyArchiveDatabaseTests")
      .appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    if let tempDirectory {
      try? FileManager.default.removeItem(at: tempDirectory)
    }
    tempDirectory = nil
    Defaults[.enabledPasteboardTypes] = savedEnabledPasteboardTypes
    Defaults[.ignoreAllAppsExceptListed] = savedIgnoreAllAppsExceptListed
    Defaults[.ignoredApps] = savedIgnoredApps
    Defaults[.ignoredPasteboardTypes] = savedIgnoredPasteboardTypes
    Defaults[.ignoreRegexp] = savedIgnoreRegexp
    try super.tearDownWithError()
  }

  @MainActor
  func testCachedTextSearchWarmsCountAgeAndAllScopes() async throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    let now = Date().timeIntervalSince1970
    _ = try database.importLegacyHistoryItems([
      historyItem(title: "Archive notes", text: "recent title", lastCopiedAt: now - 60),
      historyItem(title: "Body only", text: "archive in recent body", lastCopiedAt: now - 30),
      historyItem(title: "Old notes", text: String(repeating: "earlier ", count: 2_000) + "deepNeedle",
                  lastCopiedAt: now - 3_600),
    ])

    let cold = try await database.cachedTextSearch(query: "archive", scope: .all, limit: 10)
    XCTAssertTrue(cold.isEmpty)
    let countUsage = try await database.warmTextSearchCache(scope: .recentCount(1))
    XCTAssertEqual(countUsage.itemCount, 1)
    XCTAssertGreaterThan(countUsage.estimatedBytes, 0)
    let recent = try await database.cachedTextSearch(query: "arch", scope: .recentCount(1), limit: 10)
    XCTAssertEqual(itemTitles(recent), ["Body only"])
    let exact = try await database.cachedTextSearch(query: "arch", scope: .recentCount(1), limit: 10, prefix: false)
    XCTAssertTrue(exact.isEmpty)

    let age = ArchiveTextCacheScope.recentAge(600)
    let ageUsage = try await database.warmTextSearchCache(scope: age)
    XCTAssertEqual(ageUsage.itemCount, 2)
    let prefix = try await database.cachedTextSearch(query: "\"Arch\"", scope: age, limit: 10)
    XCTAssertEqual(itemTitles(prefix), ["Archive notes", "Body only"])
    let oldByAge = try await database.cachedTextSearch(query: "deepNeedle", scope: age, limit: 10)
    XCTAssertTrue(oldByAge.isEmpty)

    let allUsage = try await database.warmTextSearchCache(scope: .all)
    let repeatedUsage = try await database.warmTextSearchCache(scope: .all)
    XCTAssertEqual(allUsage.itemCount, 3)
    XCTAssertEqual(allUsage, repeatedUsage)
    let deep = try await database.cachedTextSearch(query: "DÉEPNÉEDLE", scope: .all, limit: 1, prefix: false)
    let item = try XCTUnwrap(deep.first)
    XCTAssertEqual(item.title, "Old notes")
    XCTAssertNil(item.searchText)
    let representation = try XCTUnwrap(item.representations.first)
    XCTAssertEqual(representation.type, NSPasteboard.PasteboardType.string.rawValue)
    XCTAssertGreaterThan(representation.size, 10_000)
    XCTAssertTrue(representation.value.isEmpty)

    _ = try await database.warmTextSearchCache(scope: age)
    let discardedAll = try await database.cachedTextSearch(query: "deepNeedle", scope: .all, limit: 1)
    XCTAssertTrue(discardedAll.isEmpty)
  }

  @MainActor
  func testCachedTextSearchReconcilesCommittedWritesFromAnotherArchiveDatabase() async throws {
    let url = tempDirectory.appending(path: "Archive.sqlite")
    let reader = try ArchiveDatabase.open(at: url)
    let writer = try ArchiveDatabase.open(at: url)
    _ = try writer.importLegacyHistoryItems([
      historyItem(title: "Older", text: "olderBody", lastCopiedAt: 100),
      historyItem(title: "Newest", text: "newestBody", lastCopiedAt: 200),
    ])
    let scope = ArchiveTextCacheScope.recentCount(1)
    _ = try await reader.warmTextSearchCache(scope: scope)
    let olderID = try itemID(titled: "Older", in: writer.archiveSnapshot())
    let copied = try writer.upsertLiveHistoryItem(historyItem(title: "Older", text: "olderBody", lastCopiedAt: 300))
    XCTAssertEqual(copied?.item.id, olderID)
    XCTAssertEqual(copied?.inserted, false)
    try writer.setPin(itemID: olderID, pin: "a", title: "PinnedAlias")
    let pinned = try await reader.cachedTextSearch(query: "pinnedAlias", scope: scope, limit: 2)
    XCTAssertEqual(pinned.map(\.id), [olderID])
    XCTAssertEqual(pinned.first?.pinKey, "a")
    try writer.setPin(itemID: olderID, pin: "b", title: "RenamedAlias")
    let priorAlias = try await reader.cachedTextSearch(query: "pinnedAlias", scope: scope, limit: 2)
    let renamed = try await reader.cachedTextSearch(query: "renamedAlias", scope: scope, limit: 2)
    XCTAssertTrue(priorAlias.isEmpty)
    XCTAssertEqual(renamed.first?.pinKey, "b")

    try writer.softDeleteItem(id: olderID)
    let deleted = try await reader.cachedTextSearch(query: "olderBody", scope: scope, limit: 2)
    let backfilled = try await reader.cachedTextSearch(query: "newestBody", scope: scope, limit: 2)
    XCTAssertTrue(deleted.isEmpty)
    XCTAssertEqual(itemTitles(backfilled), ["Newest"])
  }

  @MainActor
  func testEditingAndReorderingArchivePinsPreservesCopyRepresentations() throws {
    let url = tempDirectory.appending(path: "Archive.sqlite")
    let database = try ArchiveDatabase.open(at: url)
    let store = ArchivePopupHistoryStore(database: database)
    let plain = Data("original".utf8)
    let rich = Data(#"{\rtf1\ansi \b original}"#.utf8)
    _ = try database.upsertLiveHistoryItem(historyItem(
      title: "Original", contents: [content(.string, plain), content(.rtf, rich)]
    ))
    _ = try database.upsertLiveHistoryItem(historyItem(title: "Second", text: "second", lastCopiedAt: 200))
    let snapshot = try database.archiveSnapshot()
    let first = try itemID(titled: "Original", in: snapshot)
    let second = try itemID(titled: "Second", in: snapshot)
    try database.setPin(itemID: first, pin: "", title: nil)
    try database.setPin(itemID: second, pin: "b", title: nil)

    let rows = try store.pinnedRows()
    XCTAssertEqual(rows.map(\.originalTitle), ["Original", "Second"])
    let firstRow = try XCTUnwrap(rows.first)
    XCTAssertTrue(firstRow.isPinned)
    XCTAssertEqual(firstRow.pin, "")
    XCTAssertThrowsError(try store.editPin(firstRow, shortcut: "B", alias: "Not saved"))
    try store.editPin(firstRow, shortcut: "a", alias: "  Renamed  ")
    XCTAssertThrowsError(try database.reorderPins(itemIDs: [second]))
    XCTAssertThrowsError(try database.reorderPins(itemIDs: [second, second]))
    try store.reorderPins(Array(rows.reversed()))

    let reopened = ArchivePopupHistoryStore(database: try ArchiveDatabase.open(at: url))
    let reordered = try reopened.pinnedRows()
    XCTAssertEqual(reordered.map(\.title), ["Second", "Renamed"])
    let renamed = try XCTUnwrap(reordered.last)
    XCTAssertEqual(renamed.pin, "a")
    XCTAssertEqual(renamed.originalTitle, "Original")
    let payload = try reopened.materialize(renamed)
    XCTAssertEqual(payload.title, "Original")
    XCTAssertEqual(payload.contents.first { $0.type == NSPasteboard.PasteboardType.rtf.rawValue }?.value, rich)
    XCTAssertEqual(payload.contents.first { $0.type == NSPasteboard.PasteboardType.string.rawValue }?.value, plain)

    try reopened.setPin(renamed, pin: nil)
    XCTAssertThrowsError(try reopened.editPin(renamed, shortcut: "", alias: "Stale editor"))
    XCTAssertEqual(try reopened.pinnedRows().map(\.title), ["Second"])
  }

  @MainActor
  func testCachedTextSearchDropsRedactedDocumentEvenWhenItemStillExists() async throws {
    let url = tempDirectory.appending(path: "Archive.sqlite")
    let reader = try ArchiveDatabase.open(at: url)
    let maintenance = try ArchiveDatabase.open(at: url)
    _ = try reader.importLegacyHistoryItems([
      historyItem(title: "Binary Holder", contents: [
        content(.string, Data("redactedToken".utf8)),
        content(.png, Data("binaryToken".utf8)),
      ], lastCopiedAt: 100),
    ])
    _ = try await reader.warmTextSearchCache(scope: .all)
    let before = try await reader.cachedTextSearch(query: "redactedToken", scope: .all, limit: 10)
    XCTAssertEqual(before.first?.representations.count, 2)
    let binary = try await reader.cachedTextSearch(query: "binaryToken", scope: .all, limit: 10)
    XCTAssertTrue(binary.isEmpty)

    let report = try maintenance.performRetentionMaintenance(
      configuration: ArchiveRetentionConfiguration(plainText: .sevenDays, images: .forever, vacuumPageCount: 0),
      now: Date(timeIntervalSince1970: 100 + 8 * 24 * 60 * 60),
      batchLimit: 10
    )
    XCTAssertEqual(report.expiredRepresentationsDeleted, 1)
    let redacted = try await reader.cachedTextSearch(query: "redactedToken", scope: .all, limit: 10)
    XCTAssertTrue(redacted.isEmpty)
    let redactedTitle = try await reader.cachedTextSearch(query: "Binary Holder", scope: .all, limit: 10)
    XCTAssertTrue(redactedTitle.isEmpty)
    let id = try XCTUnwrap(before.first?.id)
    let retained = try reader.item(id: id)
    XCTAssertEqual(retained?.representations.map(\.type), [NSPasteboard.PasteboardType.png.rawValue])
  }

  @MainActor
  func testCachedTextSearchRebuildsAfterBoundedChangeJournalWraps() async throws {
    let url = tempDirectory.appending(path: "Archive.sqlite")
    let database = try ArchiveDatabase.open(at: url)
    _ = try database.importLegacyHistoryItems([historyItem(title: "Live", text: "oldBody", lastCopiedAt: 100)])
    let scope = ArchiveTextCacheScope.recentCount(1)
    _ = try await database.warmTextSearchCache(scope: scope)
    let id = try itemID(titled: "Live", in: database.archiveSnapshot())
    try database.replaceSearchDocument(itemID: id, title: "Live", text: "newBody")
    let anotherConnection = try DatabaseQueue(path: url.path)
    let journalCount = try await anotherConnection.write { db in
      try db.execute(sql: """
        WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 4096)
        INSERT INTO clipboard_items (deleted_at) SELECT '2000-01-01T00:00:00.000Z' FROM n
        """)
      return try Int.fetchOne(db, sql: "SELECT count(*) FROM archive_text_cache_changes")
    }
    XCTAssertEqual(journalCount, 4096)
    let old = try await database.cachedTextSearch(query: "oldBody", scope: scope, limit: 1)
    let current = try await database.cachedTextSearch(query: "newBody", scope: scope, limit: 1)
    XCTAssertTrue(old.isEmpty)
    XCTAssertEqual(current.map(\.id), [id])
  }

  func testArchiveDatabaseFeatureDefaultsToEnabled() {
    XCTAssertTrue(ArchiveDatabaseFeature.isEnabled(arguments: [], environment: [:]))
  }

  func testArchiveDatabaseFeatureCanBeDisabledByLaunchArgument() {
    XCTAssertFalse(
      ArchiveDatabaseFeature.isEnabled(
        arguments: ["Maccy", "--disable-archive-database"],
        environment: [:]
      )
    )
  }

  func testArchiveDatabaseFeatureCanBeDisabledByEnvironment() {
    XCTAssertFalse(
      ArchiveDatabaseFeature.isEnabled(
        arguments: [],
        environment: ["MACCY_ARCHIVE_DATABASE_DISABLED": "1"]
      )
    )
  }

  func testOpenMigratesTempDatabaseAndReportsHealthyPragmas() throws {
    let databaseURL = tempDirectory.appending(path: "Archive.sqlite")
    let database = try ArchiveDatabase.open(at: databaseURL)

    let health = try database.healthCheck()

    XCTAssertTrue(FileManager.default.fileExists(atPath: databaseURL.path))
    XCTAssertEqual(health.journalMode, "wal")
    XCTAssertEqual(health.synchronousMode, 1)
    XCTAssertTrue(health.foreignKeysEnabled)
    XCTAssertEqual(health.busyTimeoutMilliseconds, 1000)
    XCTAssertEqual(health.autoVacuumMode, 2)
    XCTAssertTrue(health.canReadSchema)
  }

  func testInitialSchemaUsesAppOwnedTables() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    let health = try database.healthCheck()

    XCTAssertTrue(health.schemaTables.contains("source_apps"))
    XCTAssertTrue(health.schemaTables.contains("clipboard_items"))
    XCTAssertTrue(health.schemaTables.contains("clipboard_representations"))
    XCTAssertTrue(health.schemaTables.contains("clipboard_search_documents"))
    XCTAssertTrue(health.schemaTables.contains("clipboard_search_docs"))
    XCTAssertTrue(health.schemaTables.contains("clipboard_search_trigrams"))
    XCTAssertTrue(health.schemaTables.contains("pins"))
    XCTAssertTrue(health.schemaTables.contains("tombstones"))
    XCTAssertTrue(health.schemaTables.contains("grdb_migrations"))
    XCTAssertFalse(health.schemaTables.contains { $0.hasPrefix("Z") })
  }

  @MainActor
  func testV7MigrationAddsAndPopulatesTrigramSearchIndex() throws {
    let databaseURL = tempDirectory.appending(path: "Archive.sqlite")
    var database: ArchiveDatabase? = try ArchiveDatabase.open(at: databaseURL)
    _ = try XCTUnwrap(database).importLegacyHistoryItems([
      historyItem(title: "Migrated Search", text: "available", lastCopiedAt: 100)
    ])
    database = nil

    let queue = try DatabaseQueue(path: databaseURL.path)
    try queue.write { database in
      try database.execute(sql: "DROP TABLE clipboard_search_trigrams")
      try database.execute(
        sql: "DELETE FROM grdb_migrations WHERE identifier = ?",
        arguments: ["v7_trigram_fuzzy_search_index"]
      )
    }

    database = try ArchiveDatabase.open(at: databaseURL)
    let migratedDatabase = try XCTUnwrap(database)

    XCTAssertTrue(try migratedDatabase.healthCheck().schemaTables.contains("clipboard_search_trigrams"))
    XCTAssertEqual(
      itemTitles(try migratedDatabase.search(
        ArchiveSearchRequest(query: "seacrh", mode: .fuzzy, limit: 10)
      ).items),
      ["Migrated Search"]
    )
  }

  func testRepresentationSchemaIncludesHybridPayloadMetadata() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    let columns = try database.representationColumnNames()

    XCTAssertTrue(columns.contains("payload_hash"))
    XCTAssertTrue(columns.contains("storage_kind"))
    XCTAssertTrue(columns.contains("relative_path"))
  }

  @MainActor
  func testStorageUsageIncludesSidecarsAndPayloadsButExcludesDeletedRows() async throws {
    let url = tempDirectory.appending(path: "Archive.sqlite")
    let payloads = ArchivePayloadStore(rootDirectory: tempDirectory.appending(path: "Payloads"))
    let database = try ArchiveDatabase.open(at: url, payloadStore: payloads, inlinePayloadThresholdBytes: 1)
    let bytes = Data("shared external data".utf8)
    _ = try database.importLegacyHistoryItems([historyItem(title: "Entry", contents: [content(.string, bytes)])])
    _ = try payloads.write(bytes)
    let usage = try await database.storageUsage()
    let expected = try ["", "-wal", "-shm"].reduce(Int64.zero) { total, suffix in
      let path = url.path + suffix
      guard FileManager.default.fileExists(atPath: path) else { return total }
      let attributes = try FileManager.default.attributesOfItem(atPath: path)
      return total + (try XCTUnwrap(attributes[.size] as? NSNumber)).int64Value
    }
    XCTAssertEqual(usage.databaseBytes, expected)
    XCTAssertEqual(usage.payloadBytes, Int64(bytes.count))
    XCTAssertEqual(usage.itemCount, 1)
    let store = ArchivePopupHistoryStore(database: database)
    try store.deleteAll()
    let afterDelete = try await store.storageUsage()
    XCTAssertEqual(afterDelete.itemCount, 0)
  }

  func testPayloadStoreWritesContentAddressedFilesByHash() throws {
    let store = ArchivePayloadStore(rootDirectory: tempDirectory.appending(path: "Payloads"))
    let data = Data("external payload seam".utf8)

    let firstPayload = try store.write(data)
    let secondPayload = try store.write(data)
    let fileURL = store.fileURL(forRelativePath: firstPayload.relativePath)

    XCTAssertEqual(firstPayload, secondPayload)
    XCTAssertEqual(firstPayload.byteCount, data.count)
    XCTAssertEqual(firstPayload.relativePath, "\(firstPayload.hash.prefix(2))/\(firstPayload.hash)")
    XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
    XCTAssertEqual(try store.read(relativePath: firstPayload.relativePath), data)
  }

  @MainActor
  func testImportsSmallPayloadInlineWhenWithinThreshold() throws {
    let payloadStore = ArchivePayloadStore(rootDirectory: tempDirectory.appending(path: "Payloads"))
    let database = try ArchiveDatabase.open(
      at: tempDirectory.appending(path: "Archive.sqlite"),
      payloadStore: payloadStore,
      inlinePayloadThresholdBytes: 10
    )
    let data = Data("small".utf8)

    let report = try database.importLegacyHistoryItems([
      historyItem(title: "Small", contents: [content(.string, data)]),
    ])
    let representation = try XCTUnwrap(database.archiveSnapshot().items.first?.representations.first)

    XCTAssertEqual(report.representationsImported, 1)
    XCTAssertEqual(representation.storageKind, .inline)
    XCTAssertEqual(representation.value, data)
    XCTAssertEqual(representation.size, data.count)
    XCTAssertNil(representation.relativePath)
    XCTAssertEqual(try payloadFileCount(in: payloadStore.rootDirectory), 0)
  }

  @MainActor
  func testImportsLargePayloadExternallyWhenAboveThreshold() throws {
    let payloadStore = ArchivePayloadStore(rootDirectory: tempDirectory.appending(path: "Payloads"))
    let database = try ArchiveDatabase.open(
      at: tempDirectory.appending(path: "Archive.sqlite"),
      payloadStore: payloadStore,
      inlinePayloadThresholdBytes: 4
    )
    let data = Data("large payload".utf8)

    let report = try database.importLegacyHistoryItems([
      historyItem(title: "Large", contents: [content(.string, data)]),
    ])
    let representation = try XCTUnwrap(database.archiveSnapshot().items.first?.representations.first)
    let relativePath = try XCTUnwrap(representation.relativePath)

    XCTAssertEqual(report.representationsImported, 1)
    XCTAssertEqual(representation.storageKind, .external)
    XCTAssertEqual(representation.value, data)
    XCTAssertEqual(representation.size, data.count)
    XCTAssertEqual(representation.payloadHash, ArchivePayloadStore.payloadHash(for: data))
    XCTAssertEqual(relativePath, ArchivePayloadStore.relativePath(forHash: ArchivePayloadStore.payloadHash(for: data)))
    XCTAssertEqual(try payloadStore.read(relativePath: relativePath), data)
  }

  @MainActor
  func testListQueriesLoadRepresentationMetadataWithoutPayloadBytes() throws {
    let payloadStore = ArchivePayloadStore(rootDirectory: tempDirectory.appending(path: "Payloads"))
    let database = try ArchiveDatabase.open(
      at: tempDirectory.appending(path: "Archive.sqlite"),
      payloadStore: payloadStore,
      inlinePayloadThresholdBytes: 10
    )
    let smallData = Data("small".utf8)
    let largeData = Data("large payload".utf8)

    try database.importLegacyHistoryItems([
      historyItem(title: "Pinned Large", contents: [content(.string, largeData)], pin: "p"),
      historyItem(title: "Recent Small", contents: [content(.string, smallData)]),
    ])

    let pinnedRepresentation = try XCTUnwrap(database.pinnedItems().first?.representations.first)
    let recentRepresentation = try XCTUnwrap(database.firstRecentPage(limit: 10).items.first?.representations.first)

    XCTAssertEqual(pinnedRepresentation.storageKind, .external)
    XCTAssertEqual(pinnedRepresentation.value, Data())
    XCTAssertEqual(pinnedRepresentation.size, largeData.count)
    XCTAssertTrue(pinnedRepresentation.hasPayload)
    XCTAssertEqual(recentRepresentation.storageKind, .inline)
    XCTAssertEqual(recentRepresentation.value, Data())
    XCTAssertEqual(recentRepresentation.size, smallData.count)
    XCTAssertTrue(recentRepresentation.hasPayload)
  }

  @MainActor
  func testArchivePopupHistoryStoreMaterializesExternalPayloadForSelection() throws {
    let payloadStore = ArchivePayloadStore(rootDirectory: tempDirectory.appending(path: "Payloads"))
    let database = try ArchiveDatabase.open(
      at: tempDirectory.appending(path: "Archive.sqlite"),
      payloadStore: payloadStore,
      inlinePayloadThresholdBytes: 1
    )
    let data = Data("materialized external payload".utf8)
    try database.importLegacyHistoryItems([
      historyItem(title: "External", contents: [content(.string, data)]),
    ])
    let store = ArchivePopupHistoryStore(database: database)
    let row = try XCTUnwrap(store.loadInitialRows(recentLimit: 1).recentRows.first)

    let item = try store.materialize(row)

    XCTAssertEqual(item.contents.first?.value, data)
    XCTAssertEqual(item.text, String(data: data, encoding: .utf8))
  }

  @MainActor
  func testArchivePreviewMaterializesSelectedExternalPayload() async throws {
    let payloadStore = ArchivePayloadStore(rootDirectory: tempDirectory.appending(path: "Payloads"))
    let database = try ArchiveDatabase.open(
      at: tempDirectory.appending(path: "Archive.sqlite"), payloadStore: payloadStore, inlinePayloadThresholdBytes: 4
    )
    let text = "synthetic preview contents"
    let item = historyItem(title: "Preview Item", text: text, lastCopiedAt: 1)
    item.application = "com.apple.finder"
    _ = try database.importLegacyHistoryItems([item])
    let store = ArchivePopupHistoryStore(database: database)
    let page = try store.loadInitialPage(limit: 1, contentFilter: .all)
    let row = try XCTUnwrap(page.rows.first)

    let preview = try await store.materializeForPreview(row)

    XCTAssertEqual(preview.text, text)
    XCTAssertEqual(preview.title, "Preview Item")
    XCTAssertFalse(try XCTUnwrap(row.sourceAppName).isEmpty)
  }

  @MainActor
  func testPopupRowsKeepMissingExternalPayloadVisibleAndActionsRemainLossless() async throws {
    let payloadStore = ArchivePayloadStore(rootDirectory: tempDirectory.appending(path: "PopupPayloads"))
    let database = try ArchiveDatabase.open(
      at: tempDirectory.appending(path: "PopupMetadata.sqlite"), payloadStore: payloadStore, inlinePayloadThresholdBytes: 4
    )
    let png = Data([0, 1, 2, 3, 4, 5, 6, 7])
    let rtf = Data("{\\rtf1 popupneedle content}".utf8)
    let text = Data("ok".utf8)
    let title = "popupneedle pinned image"
    _ = try database.importLegacyHistoryItems([
      historyItem(title: title, contents: [content(.string, text), content(.png, png), content(.rtf, rtf)], pin: "a"),
      historyItem(title: "popupneedle recent", text: "recent text", lastCopiedAt: 2),
      historyItem(title: "popupneedle older", text: "older text", lastCopiedAt: 1)
    ])
    let snapshot = try database.archiveSnapshot()
    let archived = try XCTUnwrap(snapshot.items.first { $0.title == title })
    let representation = try XCTUnwrap(archived.representations.first { $0.type == NSPasteboard.PasteboardType.rtf.rawValue })
    let externalPath = try XCTUnwrap(representation.relativePath)
    let file = payloadStore.fileURL(forRelativePath: externalPath)
    try FileManager.default.removeItem(at: file)

    let originalPageSize = Defaults[.popupRecentPageSize]
    let originalSearchMode = Defaults[.searchMode]
    defer {
      Defaults[.popupRecentPageSize] = originalPageSize
      Defaults[.searchMode] = originalSearchMode
    }
    Defaults[.popupRecentPageSize] = 1
    Defaults[.searchMode] = .exact
    let store = ArchivePopupHistoryStore(database: database)
    let history = History(popupHistoryStore: store)
    try await history.load()
    let pinned = try XCTUnwrap(history.pinnedItems.first)
    XCTAssertEqual(pinned.title, title)
    XCTAssertEqual(pinned.pin, "a")
    XCTAssertTrue(pinned.hasImage)
    XCTAssertNil(pinned.item)
    XCTAssertTrue(history.hasMoreRecentRows)
    let paged = await history.loadMoreRecentRows()
    XCTAssertTrue(paged)
    XCTAssertEqual(history.unpinnedItems.map(\.title), ["popupneedle recent", "popupneedle older"])

    let hits = try await store.search(ArchiveSearchRequest(query: "popupneedle", mode: .exact, limit: 10))
    let row = try XCTUnwrap(hits.rows.first { $0.title == title })
    XCTAssertEqual(row.id, pinned.id)
    XCTAssertEqual(row.imageContent?.size, png.count)
    history.searchQuery = "pinned image"
    for _ in 0..<100 where history.searchStatus == .searching {
      try await Task.sleep(for: .milliseconds(20))
    }
    let searchHit = try XCTUnwrap(history.items.first { $0.id == row.id })
    XCTAssertEqual(history.searchStatus, .succeeded)
    XCTAssertEqual(searchHit.title, title)
    XCTAssertNil(searchHit.item)
    XCTAssertThrowsError(try searchHit.materializeForAction())
    let thumbnailData = try await store.imageDataForThumbnail(row)
    XCTAssertEqual(thumbnailData, png, "Thumbnail loading must not resolve the missing RTF representation")

    try rtf.write(to: file)
    let restored = try searchHit.materializeForAction()
    XCTAssertEqual(restored.title, title)
    XCTAssertEqual(restored.pin, "a")
    XCTAssertEqual(Dictionary(uniqueKeysWithValues: restored.contents.map { ($0.type, $0.value) }), [
      NSPasteboard.PasteboardType.string.rawValue: text,
      NSPasteboard.PasteboardType.png.rawValue: png,
      NSPasteboard.PasteboardType.rtf.rawValue: rtf
    ])
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    Clipboard(pasteboard: pasteboard).copy(restored)
    XCTAssertEqual(pasteboard.data(forType: .png), png)
    XCTAssertEqual(pasteboard.data(forType: .rtf), rtf)
    XCTAssertEqual(pasteboard.string(forType: .string), "ok")
  }

  @MainActor
  func testSearchBatchMaterializesPayloadsAndSkipsMissingFiles() async throws {
    let payloadStore = ArchivePayloadStore(rootDirectory: tempDirectory.appending(path: "Payloads"))
    let database = try ArchiveDatabase.open(
      at: tempDirectory.appending(path: "Archive.sqlite"), payloadStore: payloadStore, inlinePayloadThresholdBytes: 4
    )
    _ = try database.importLegacyHistoryItems([
      historyItem(title: "Archive Inline", text: "ok", lastCopiedAt: 1),
      historyItem(title: "Archive External", text: "external text", lastCopiedAt: 2),
      historyItem(title: "Archive Missing", text: "missing text", lastCopiedAt: 3)
    ])
    let snapshot = try database.archiveSnapshot()
    let missing = try XCTUnwrap(snapshot.items.first { $0.title == "Archive Missing" })
    let path = try XCTUnwrap(missing.representations.first?.relativePath)
    try FileManager.default.removeItem(at: payloadStore.fileURL(forRelativePath: path))
    let store = ArchivePopupHistoryStore(database: database)
    let page = try await store.search(ArchiveSearchRequest(query: "archive", mode: .exact, limit: 10))

    let results = try await store.materializeSearchRows(page.rows)

    let healthyRows = page.rows.filter { $0.title != "Archive Missing" }
    XCTAssertEqual(results.map { $0.1.title }, healthyRows.map(\.title))
    XCTAssertEqual(
      Dictionary(uniqueKeysWithValues: results.map { ($0.1.title, $0.1.text) }),
      ["Archive External": "external text", "Archive Inline": "ok"]
    )
    XCTAssertEqual(results.map { $0.0.id }, healthyRows.map(\.id))
  }

  @MainActor
  func testMissingExternalPayloadFileThrowsExplicitError() throws {
    let payloadStore = ArchivePayloadStore(rootDirectory: tempDirectory.appending(path: "Payloads"))
    let database = try ArchiveDatabase.open(
      at: tempDirectory.appending(path: "Archive.sqlite"),
      payloadStore: payloadStore,
      inlinePayloadThresholdBytes: 1
    )
    let data = Data("missing external payload".utf8)
    try database.importLegacyHistoryItems([
      historyItem(title: "Missing", contents: [content(.string, data)]),
    ])
    let snapshot = try database.archiveSnapshot()
    let itemID = try XCTUnwrap(snapshot.items.first?.id)
    let relativePath = try XCTUnwrap(snapshot.items.first?.representations.first?.relativePath)
    try FileManager.default.removeItem(at: payloadStore.fileURL(forRelativePath: relativePath))

    XCTAssertThrowsError(try database.item(id: itemID)) { error in
      XCTAssertEqual(error as? ArchivePayloadStoreError, .missingExternalFile(relativePath: relativePath))
    }
  }

  @MainActor
  func testHistoryLoadKeepsAllMetadataRowsWhenExternalPayloadFileIsMissing() async throws {
    let payloadStore = ArchivePayloadStore(rootDirectory: tempDirectory.appending(path: "Payloads"))
    let database = try ArchiveDatabase.open(
      at: tempDirectory.appending(path: "Archive.sqlite"),
      payloadStore: payloadStore,
      inlinePayloadThresholdBytes: 4
    )
    try database.importLegacyHistoryItems([
      historyItem(title: "Healthy", text: "ok", lastCopiedAt: 1),
      historyItem(title: "Missing", text: "external payload", lastCopiedAt: 2)
    ])
    let snapshot = try database.archiveSnapshot()
    let missingItem = try XCTUnwrap(snapshot.items.first { $0.title == "Missing" })
    let relativePath = try XCTUnwrap(missingItem.representations.first?.relativePath)
    try FileManager.default.removeItem(at: payloadStore.fileURL(forRelativePath: relativePath))
    let store = ArchivePopupHistoryStore(database: database)
    let history = History(
      historyStore: RecordingLegacyHistoryStore(items: []),
      popupHistoryStore: store
    )

    try await history.load()

    XCTAssertEqual(Set(history.items.map(\.title)), ["Healthy", "Missing"])
    XCTAssertEqual(try store.loadInitialRows(recentLimit: 10).recentRows.count, 2)
  }

  @MainActor
  func testImportDeduplicatesExternalPayloadFilesByHash() throws {
    let payloadStore = ArchivePayloadStore(rootDirectory: tempDirectory.appending(path: "Payloads"))
    let database = try ArchiveDatabase.open(
      at: tempDirectory.appending(path: "Archive.sqlite"),
      payloadStore: payloadStore,
      inlinePayloadThresholdBytes: 1
    )
    let data = Data("shared large payload".utf8)

    let report = try database.importLegacyHistoryItems([
      historyItem(title: "First", contents: [content(.string, data)]),
      historyItem(title: "Second", contents: [content(.string, data)]),
    ])
    let representations = try database.archiveSnapshot().items.flatMap(\.representations)

    XCTAssertEqual(report.representationsImported, 2)
    XCTAssertEqual(Set(representations.map(\.storageKind)), [.external])
    XCTAssertEqual(Set(representations.compactMap(\.relativePath)).count, 1)
    XCTAssertEqual(try payloadFileCount(in: payloadStore.rootDirectory), 1)
  }

  @MainActor
  func testFindsExternalPayloadFilesNotReferencedByArchive() throws {
    let payloadStore = ArchivePayloadStore(rootDirectory: tempDirectory.appending(path: "Payloads"))
    let database = try ArchiveDatabase.open(
      at: tempDirectory.appending(path: "Archive.sqlite"),
      payloadStore: payloadStore,
      inlinePayloadThresholdBytes: 1
    )
    _ = try database.importLegacyHistoryItems([
      historyItem(
        title: "Referenced",
        contents: [content(.string, Data("referenced payload".utf8))]
      ),
    ])
    let orphanData = Data("orphan payload".utf8)
    let orphan = try payloadStore.write(orphanData)

    let orphans = try database.orphanedExternalPayloadFiles()

    XCTAssertEqual(orphans, [
      ArchivePayloadFile(relativePath: orphan.relativePath, byteCount: orphanData.count),
    ])
  }

  @MainActor
  func testCleanupRemovesOnlyUnreferencedExternalPayloadFiles() throws {
    let payloadStore = ArchivePayloadStore(rootDirectory: tempDirectory.appending(path: "Payloads"))
    let database = try ArchiveDatabase.open(
      at: tempDirectory.appending(path: "Archive.sqlite"),
      payloadStore: payloadStore,
      inlinePayloadThresholdBytes: 1
    )
    let referencedData = Data("referenced payload".utf8)
    _ = try database.importLegacyHistoryItems([
      historyItem(title: "Referenced", contents: [content(.string, referencedData)]),
    ])
    let referencedPath = try XCTUnwrap(database.archiveSnapshot().items.first?.representations.first?.relativePath)
    let orphanData = Data("orphan payload".utf8)
    let orphan = try payloadStore.write(orphanData)

    let deleted = try database.cleanupOrphanedExternalPayloadFiles()

    XCTAssertEqual(deleted, [
      ArchivePayloadFile(relativePath: orphan.relativePath, byteCount: orphanData.count),
    ])
    XCTAssertFalse(FileManager.default.fileExists(
      atPath: payloadStore.fileURL(forRelativePath: orphan.relativePath).path
    ))
    XCTAssertTrue(FileManager.default.fileExists(
      atPath: payloadStore.fileURL(forRelativePath: referencedPath).path
    ))
    XCTAssertEqual(try database.orphanedExternalPayloadFiles(), [])
  }

  @MainActor
  func testPermanentDeleteCleansExternalPayloadAfterLastReferenceIsRemoved() throws {
    let payloadStore = ArchivePayloadStore(rootDirectory: tempDirectory.appending(path: "Payloads"))
    let database = try ArchiveDatabase.open(
      at: tempDirectory.appending(path: "Archive.sqlite"),
      payloadStore: payloadStore,
      inlinePayloadThresholdBytes: 1
    )
    let sharedData = Data("shared delete payload".utf8)
    _ = try database.importLegacyHistoryItems([
      historyItem(title: "First", contents: [content(.string, sharedData)]),
      historyItem(title: "Second", contents: [content(.string, sharedData)]),
    ])
    let snapshot = try database.archiveSnapshot()
    let firstID = try itemID(titled: "First", in: snapshot)
    let secondID = try itemID(titled: "Second", in: snapshot)
    let relativePath = try XCTUnwrap(snapshot.items.first?.representations.first?.relativePath)

    XCTAssertEqual(try database.deleteItemPermanently(id: firstID), [])
    XCTAssertTrue(FileManager.default.fileExists(
      atPath: payloadStore.fileURL(forRelativePath: relativePath).path
    ))

    let deleted = try database.deleteItemPermanently(id: secondID)

    XCTAssertEqual(deleted, [ArchivePayloadFile(relativePath: relativePath, byteCount: sharedData.count)])
    XCTAssertFalse(FileManager.default.fileExists(
      atPath: payloadStore.fileURL(forRelativePath: relativePath).path
    ))
  }

  @MainActor
  func testRetentionDeletesExpiredRepresentationsButKeepsRetainedText() throws {
    let payloadStore = ArchivePayloadStore(rootDirectory: tempDirectory.appending(path: "Payloads"))
    let database = try ArchiveDatabase.open(
      at: tempDirectory.appending(path: "Archive.sqlite"),
      payloadStore: payloadStore,
      inlinePayloadThresholdBytes: 1
    )
    let imagePayload = Data("expired image payload".utf8)
    try database.importLegacyHistoryItems([
      historyItem(
        title: "Mixed",
        contents: [
          content(.string, Data("kept text".utf8)),
          content(.png, imagePayload),
        ],
        lastCopiedAt: 100
      ),
    ])
    let imagePath = try XCTUnwrap(database.archiveSnapshot().items.first?.representations.first {
      $0.type == NSPasteboard.PasteboardType.png.rawValue
    }?.relativePath)

    let report = try database.performRetentionMaintenance(
      configuration: ArchiveRetentionConfiguration(
        plainText: .forever,
        images: .sevenDays,
        vacuumPageCount: 0
      ),
      now: Date(timeIntervalSince1970: 100 + 8 * 24 * 60 * 60),
      batchLimit: 10
    )
    let item = try XCTUnwrap(database.archiveSnapshot().items.first)

    XCTAssertEqual(report.expiredRepresentationsDeleted, 1)
    XCTAssertEqual(report.expiredItemsSoftDeleted, 0)
    XCTAssertNil(item.deletedAt)
    XCTAssertEqual(item.representations.map(\.type), [NSPasteboard.PasteboardType.string.rawValue])
    XCTAssertEqual(try database.searchIndexItemIDs(matching: "kept"), [item.id])
    XCTAssertFalse(FileManager.default.fileExists(atPath: payloadStore.fileURL(forRelativePath: imagePath).path))
  }

  @MainActor
  func testRetentionPurgesExpiredRepresentationSearchDocumentsAndRebuildsIndex() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    try database.importLegacyHistoryItems([
      historyItem(
        title: "Binary Holder",
        contents: [
          content(.string, Data("secret token".utf8)),
          content(.png, Data("retained image".utf8)),
        ],
        lastCopiedAt: 100
      ),
    ])
    let itemID = try XCTUnwrap(database.archiveSnapshot().items.first?.id)
    XCTAssertEqual(try database.searchIndexItemIDs(matching: "secret"), [itemID])

    let report = try database.performRetentionMaintenance(
      configuration: ArchiveRetentionConfiguration(
        plainText: .sevenDays,
        images: .forever,
        vacuumPageCount: 0
      ),
      now: Date(timeIntervalSince1970: 100 + 8 * 24 * 60 * 60),
      batchLimit: 10
    )
    let item = try XCTUnwrap(database.archiveSnapshot().items.first)

    XCTAssertEqual(report.expiredRepresentationsDeleted, 1)
    XCTAssertEqual(report.expiredItemsSoftDeleted, 0)
    XCTAssertNil(item.deletedAt)
    XCTAssertEqual(item.representations.map(\.type), [NSPasteboard.PasteboardType.png.rawValue])
    XCTAssertNil(item.searchTitle)
    XCTAssertNil(item.searchText)
    XCTAssertEqual(try database.searchIndexItemIDs(matching: "secret"), [])
  }

  @MainActor
  func testRetentionSoftDeletesItemsWhenAllRepresentationsExpireAndWritesTombstone() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    try database.importLegacyHistoryItems([
      historyItem(title: "Expired", text: "expired", lastCopiedAt: 100),
    ])

    let report = try database.performRetentionMaintenance(
      configuration: ArchiveRetentionConfiguration(
        plainText: .sevenDays,
        tombstones: .forever,
        vacuumPageCount: 0
      ),
      now: Date(timeIntervalSince1970: 100 + 8 * 24 * 60 * 60),
      batchLimit: 10
    )
    let item = try XCTUnwrap(database.archiveSnapshot().items.first)
    let tombstone = try XCTUnwrap(database.tombstones().first)

    XCTAssertEqual(report.expiredRepresentationsDeleted, 1)
    XCTAssertEqual(report.expiredItemsSoftDeleted, 1)
    XCTAssertNotNil(item.deletedAt)
    XCTAssertEqual(tombstone.entityKind, "clipboard_item")
    XCTAssertEqual(tombstone.entityID, String(item.id))
    XCTAssertEqual(tombstone.reason, "retention_expired")
  }

  @MainActor
  func testRetentionExemptsPinnedItems() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    try database.importLegacyHistoryItems([
      historyItem(title: "Pinned", text: "pinned", lastCopiedAt: 100, pin: "p"),
    ])

    let report = try database.performRetentionMaintenance(
      configuration: ArchiveRetentionConfiguration(
        plainText: .sevenDays,
        vacuumPageCount: 0
      ),
      now: Date(timeIntervalSince1970: 100 + 8 * 24 * 60 * 60),
      batchLimit: 10
    )
    let item = try XCTUnwrap(database.archiveSnapshot().items.first)

    XCTAssertEqual(report.expiredRepresentationsDeleted, 0)
    XCTAssertEqual(report.expiredItemsSoftDeleted, 0)
    XCTAssertNil(item.deletedAt)
    XCTAssertEqual(item.representations.count, 1)
  }

  @MainActor
  func testRetentionSoftDeletesItemsOverMaximumCount() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    try database.importLegacyHistoryItems([
      historyItem(title: "Oldest", text: "oldest", lastCopiedAt: 100),
      historyItem(title: "Pinned Old", text: "pinned", lastCopiedAt: 150, pin: "p"),
      historyItem(title: "Middle", text: "middle", lastCopiedAt: 200),
      historyItem(title: "Newest", text: "newest", lastCopiedAt: 300),
    ])

    let report = try database.performRetentionMaintenance(
      configuration: ArchiveRetentionConfiguration(
        maximumItemCount: 2,
        vacuumPageCount: 0
      ),
      now: Date(timeIntervalSince1970: 400),
      batchLimit: 10
    )
    let snapshot = try database.archiveSnapshot()

    XCTAssertEqual(report.countLimitedItemsSoftDeleted, 1)
    XCTAssertNotNil(snapshot.items.first { $0.title == "Oldest" }?.deletedAt)
    XCTAssertNil(snapshot.items.first { $0.title == "Middle" }?.deletedAt)
    XCTAssertNil(snapshot.items.first { $0.title == "Newest" }?.deletedAt)
    XCTAssertNil(snapshot.items.first { $0.title == "Pinned Old" }?.deletedAt)
  }

  @MainActor
  func testRetentionPhysicallyDeletesExpiredTombstonesAndCleansPayloads() throws {
    let payloadStore = ArchivePayloadStore(rootDirectory: tempDirectory.appending(path: "Payloads"))
    let database = try ArchiveDatabase.open(
      at: tempDirectory.appending(path: "Archive.sqlite"),
      payloadStore: payloadStore,
      inlinePayloadThresholdBytes: 1
    )
    let payload = Data("deleted external payload".utf8)
    try database.importLegacyHistoryItems([
      historyItem(title: "Deleted", contents: [content(.string, payload)]),
    ])
    let snapshot = try database.archiveSnapshot()
    let itemID = try XCTUnwrap(snapshot.items.first?.id)
    let relativePath = try XCTUnwrap(snapshot.items.first?.representations.first?.relativePath)
    try database.softDeleteItem(id: itemID, at: Date(timeIntervalSince1970: 100))

    let report = try database.performRetentionMaintenance(
      configuration: ArchiveRetentionConfiguration(
        tombstones: .sevenDays,
        vacuumPageCount: 0
      ),
      now: Date(timeIntervalSince1970: 100 + 8 * 24 * 60 * 60),
      batchLimit: 10
    )

    XCTAssertEqual(report.tombstonedItemsPhysicallyDeleted, 1)
    XCTAssertEqual(report.externalPayloadsDeleted, [ArchivePayloadFile(relativePath: relativePath, byteCount: payload.count)])
    XCTAssertEqual(try database.archiveSnapshot().items, [])
    XCTAssertEqual(try database.tombstones(), [])
    XCTAssertFalse(FileManager.default.fileExists(atPath: payloadStore.fileURL(forRelativePath: relativePath).path))
  }

  func testArchiveMaintenanceSchedulerInstallsRecurringTimer() {
    let scheduler = ArchiveMaintenanceScheduler()

    XCTAssertFalse(scheduler.isScheduled)
    scheduler.start(interval: 60) {}
    XCTAssertTrue(scheduler.isScheduled)
    scheduler.stop()
    XCTAssertFalse(scheduler.isScheduled)
  }

  func testArchiveMaintenanceSchedulerSkipsOverlappingRuns() {
    let scheduler = ArchiveMaintenanceScheduler()
    var reentrantWasSkipped = false

    let outerRan = scheduler.runOnceIfIdle {
      reentrantWasSkipped = !scheduler.runOnceIfIdle {}
    }
    let laterRan = scheduler.runOnceIfIdle {}

    XCTAssertTrue(outerRan)
    XCTAssertTrue(reentrantWasSkipped)
    XCTAssertTrue(laterRan)
  }

  func testFTS5CapabilitySmokeTest() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    let health = try database.healthCheck()

    XCTAssertTrue(health.fts5Available)
  }

  func testSearchIndexUsesExternalContentUnicodeAndPrefixOptions() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    let health = try database.healthCheck()
    let definition = try XCTUnwrap(database.searchIndexDefinition())

    XCTAssertTrue(health.schemaTables.contains("clipboard_search_documents"))
    XCTAssertTrue(health.schemaTables.contains("clipboard_search_trigrams"))
    XCTAssertTrue(definition.contains("content='clipboard_search_documents'"), definition)
    XCTAssertTrue(definition.contains("content_rowid='item_id'"), definition)
    XCTAssertTrue(definition.contains("unicode61 remove_diacritics 1"), definition)
    XCTAssertTrue(definition.contains("prefix='2 3 4'"), definition)
  }

  @MainActor
  func testSearchIndexMatchesInsertedDocumentsWithPrefixAndDiacriticFolding() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    try database.importLegacyHistoryItems([
      historyItem(title: "Café Archive", text: "résumé searchable", lastCopiedAt: 100),
      historyItem(title: "Other", text: "unrelated", lastCopiedAt: 200),
    ])
    let itemID = try itemID(titled: "Café Archive", in: database.archiveSnapshot())

    XCTAssertEqual(try database.searchIndexItemIDs(matching: "cafe"), [itemID])
    XCTAssertEqual(try database.searchIndexItemIDs(matching: "arch*"), [itemID])
    XCTAssertEqual(try database.searchIndexItemIDs(matching: "resume"), [itemID])
  }

  @MainActor
  func testSearchIndexUpdateDeleteAndRebuildStayInSync() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    try database.importLegacyHistoryItems([
      historyItem(title: "Original", text: "oldtoken", lastCopiedAt: 100),
    ])
    let itemID = try itemID(titled: "Original", in: database.archiveSnapshot())

    try database.replaceSearchDocument(itemID: itemID, title: "Updated", text: "newtoken")
    XCTAssertEqual(try database.searchIndexItemIDs(matching: "oldtoken"), [])
    XCTAssertEqual(try database.searchIndexItemIDs(matching: "newtoken"), [itemID])
    XCTAssertEqual(
      itemTitles(try database.search(ArchiveSearchRequest(query: "newtken", mode: .fuzzy, limit: 10)).items),
      ["Original"]
    )

    try database.deleteSearchDocument(itemID: itemID)
    XCTAssertEqual(try database.searchIndexItemIDs(matching: "newtoken"), [])
    XCTAssertEqual(
      try database.search(ArchiveSearchRequest(query: "newtken", mode: .fuzzy, limit: 10)).items,
      []
    )

    try database.replaceSearchDocument(itemID: itemID, title: "Rebuilt", text: "rebuiltneedle")
    try database.rebuildSearchIndex()
    XCTAssertEqual(try database.searchIndexItemIDs(matching: "rebuiltneedle"), [itemID])
    XCTAssertEqual(
      itemTitles(try database.search(ArchiveSearchRequest(query: "rebultneedle", mode: .fuzzy, limit: 10)).items),
      ["Original"]
    )
  }

  @MainActor
  func testArchiveSearchExactAndPrefixReturnBoundedPages() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    try database.importLegacyHistoryItems([
      historyItem(title: "Alpha Archive", text: "common token", lastCopiedAt: 100),
      historyItem(title: "Beta Archive", text: "common token", lastCopiedAt: 200),
      historyItem(title: "Gamma Archive", text: "common token", lastCopiedAt: 300),
      historyItem(title: "Deleted Archive", text: "common token", lastCopiedAt: 400),
      historyItem(title: "Alphabet Soup", text: "prefix token", lastCopiedAt: 500),
    ])
    let deletedID = try itemID(titled: "Deleted Archive", in: database.archiveSnapshot())
    try database.softDeleteItem(id: deletedID)

    let firstPage = try database.search(ArchiveSearchRequest(query: "archive", mode: .exact, limit: 2))
    let nextOffset = try XCTUnwrap(firstPage.nextOffset)
    let secondPage = try database.search(ArchiveSearchRequest(
      query: "archive",
      mode: .exact,
      limit: 2,
      offset: nextOffset
    ))
    let exactPrefixPage = try database.search(ArchiveSearchRequest(query: "alph", mode: .exact, limit: 10))
    let prefixPage = try database.search(ArchiveSearchRequest(query: "alph", mode: .prefix, limit: 10))

    XCTAssertEqual(itemTitles(firstPage.items), ["Gamma Archive", "Beta Archive"])
    XCTAssertTrue(firstPage.hasMore)
    XCTAssertEqual(itemTitles(secondPage.items), ["Alpha Archive"])
    XCTAssertFalse(secondPage.hasMore)
    XCTAssertEqual(exactPrefixPage.items, [])
    XCTAssertEqual(itemTitles(prefixPage.items), ["Alphabet Soup", "Alpha Archive"])
    XCTAssertTrue(firstPage.items.allSatisfy { $0.representations.isEmpty })
  }

  @MainActor
  func testArchiveSearchFiltersBeforeOffsetsAndCandidateLimits() async throws {
    Defaults[.enabledPasteboardTypes] = Set(StorageType.all.types)
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    _ = try database.importLegacyHistoryItems([
      historyItem(title: "Archive Image A", contents: [content(.png, Data([1]))], lastCopiedAt: 100),
      historyItem(title: "Archive Image B", contents: [content(.jpeg, Data([2]))], lastCopiedAt: 200),
      historyItem(title: "Archive Noise A", text: "a", lastCopiedAt: 300),
      historyItem(title: "Archive Noise B", text: "b", lastCopiedAt: 400),
    ])

    let queries: [(ArchiveSearchMode, String)] = [
      (.exact, "archive"), (.prefix, "arch"), (.fuzzy, "arcive"), (.regexp, "Image [AB]"), (.mixed, "Image [AB]"),
    ]
    for (mode, query) in queries {
      let firstPage = try await database.searchAsync(ArchiveSearchRequest(
        query: query, mode: mode, limit: 1, candidateLimit: 2, contentFilter: .images
      ))
      let nextOffset = try XCTUnwrap(firstPage.nextOffset, "Mode: \(mode)")
      let secondPage = try await database.searchAsync(ArchiveSearchRequest(
        query: query, mode: mode, limit: 1, offset: nextOffset, candidateLimit: 2, contentFilter: .images
      ))

      XCTAssertEqual(Set(itemTitles(firstPage.items + secondPage.items)), ["Archive Image A", "Archive Image B"])
      XCTAssertNil(secondPage.nextOffset)
    }
  }

  @MainActor
  func testArchiveSearchFuzzyAndRegexPostFilterBoundedCandidates() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    try database.importLegacyHistoryItems([
      historyItem(title: "Regex Match Target", text: "older", lastCopiedAt: 100),
      historyItem(title: "Archive Cancellation", text: "middle", lastCopiedAt: 200),
      historyItem(title: "Recent Noise", text: "newer", lastCopiedAt: 300),
    ])

    let fuzzyPage = try database.search(ArchiveSearchRequest(
      query: "Arcive",
      mode: .fuzzy,
      limit: 10,
      candidateLimit: 2
    ))
    let boundedFuzzyPage = try database.search(ArchiveSearchRequest(
      query: "Arcive",
      mode: .fuzzy,
      limit: 10,
      candidateLimit: 1
    ))
    let regexPage = try database.search(ArchiveSearchRequest(
      query: "Regex.*Target",
      mode: .regexp,
      limit: 10,
      candidateLimit: 3
    ))
    let boundedRegexPage = try database.search(ArchiveSearchRequest(
      query: "Regex.*Target",
      mode: .regexp,
      limit: 10,
      candidateLimit: 2
    ))
    let invalidRegexPage = try database.search(ArchiveSearchRequest(
      query: "[",
      mode: .regexp,
      limit: 10,
      candidateLimit: 3
    ))

    XCTAssertEqual(itemTitles(fuzzyPage.items), ["Archive Cancellation"])
    XCTAssertEqual(itemTitles(boundedFuzzyPage.items), ["Archive Cancellation"])
    XCTAssertEqual(itemTitles(regexPage.items), ["Regex Match Target"])
    XCTAssertEqual(boundedRegexPage.items, [])
    XCTAssertEqual(invalidRegexPage.items, [])
  }

  @MainActor
  func testAsyncArchiveSearchMatchesSynchronousSearchAcrossModes() async throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    _ = try database.importLegacyHistoryItems([
      historyItem(title: "Alpha Archive", text: "common token", lastCopiedAt: 100),
      historyItem(title: "Beta Archive", text: "common token", lastCopiedAt: 200),
      historyItem(title: "Gamma Archive", text: "common token", lastCopiedAt: 300)
    ])
    let store = ArchivePopupHistoryStore(database: database)
    for mode: ArchiveSearchMode in [.exact, .prefix, .fuzzy, .regexp, .mixed] {
      let request = ArchiveSearchRequest(query: "archive", mode: mode, limit: 2)
      let expected = try database.search(request)
      let page = try await store.search(request)
      XCTAssertEqual(page.rows.map(\.title), itemTitles(expected.items))
      XCTAssertEqual(page.nextOffset, expected.nextOffset)
    }
  }

  @MainActor
  func testAsyncArchiveSearchCancellationDoesNotBreakSubsequentReads() async throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    _ = try database.importLegacyHistoryItems([
      historyItem(title: "Archive", text: "synthetic text", lastCopiedAt: 100)
    ])
    let store = ArchivePopupHistoryStore(database: database)
    let request = ArchiveSearchRequest(query: "archive", mode: .mixed, limit: 2)
    let task = Task { try await store.search(request) }
    task.cancel()
    do {
      _ = try await task.value
      XCTFail("Cancelled search must not return results")
    } catch is CancellationError {
      // Expected: cancellation must not affect the shared database pool.
    }
    let page = try await store.search(request)
    XCTAssertEqual(page.rows.map(\.title), ["Archive"])
  }

  @MainActor
  func testAsyncFuzzySearchAllowsUIWorkAndCancelsInFlight() async throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    let text = Array(repeating: "abcdefghijklmnopqrstuvwxyz0123456789", count: 150).joined(separator: " ")
    _ = try database.importLegacyHistoryItems((0..<300).map { index in
      historyItem(title: "Candidate \(index)", text: text, lastCopiedAt: TimeInterval(index))
    })
    let store = ArchivePopupHistoryStore(database: database)
    var finished = false
    let task = Task {
      defer { finished = true }
      return try await store.search(ArchiveSearchRequest(
        query: "abcdefghijklmnopqrstuvwxzy0123456789", mode: .fuzzy, limit: 10
      ))
    }
    try await Task.sleep(for: .milliseconds(20))
    XCTAssertFalse(finished, "UI actor must run while fuzzy search is still processing")
    let start = ContinuousClock.now
    task.cancel()
    do {
      _ = try await task.value
      XCTFail("In-flight search must stop after cancellation")
    } catch is CancellationError {
      XCTAssertLessThan(start.duration(to: .now), .seconds(1))
    }
    let page = try await store.search(ArchiveSearchRequest(query: "Candidate", mode: .exact, limit: 2))
    XCTAssertEqual(page.rows.count, 2)
  }

  @MainActor
  func testArchiveFuzzySearchHandlesTyposPartialMatchesAndRelevance() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    _ = try database.importLegacyHistoryItems([
      historyItem(title: "Search Guide", text: "exact match", lastCopiedAt: 100),
      historyItem(title: "Searxh Guide", text: "newer typo", lastCopiedAt: 400),
      historyItem(title: "Archive Notes", text: "partial match", lastCopiedAt: 300),
      historyItem(title: "Résumé Draft", text: "diacritic match", lastCopiedAt: 200)
    ])

    let transposedPage = try database.search(ArchiveSearchRequest(
      query: "seacrh",
      mode: .fuzzy,
      limit: 10
    ))
    let partialPage = try database.search(ArchiveSearchRequest(query: "arch", mode: .fuzzy, limit: 10))
    let diacriticPage = try database.search(ArchiveSearchRequest(query: "resume", mode: .fuzzy, limit: 10))
    let rankedPage = try database.search(ArchiveSearchRequest(query: "search", mode: .fuzzy, limit: 10))

    // Six-character terms allow one typo, not the two needed for "Searxh".
    XCTAssertEqual(itemTitles(transposedPage.items), ["Search Guide"])
    XCTAssertEqual(itemTitles(partialPage.items), ["Archive Notes", "Search Guide"])
    XCTAssertEqual(itemTitles(diacriticPage.items), ["Résumé Draft"])
    XCTAssertEqual(itemTitles(rankedPage.items), ["Search Guide", "Searxh Guide"])
  }

  @MainActor
  func testArchiveFuzzySearchFindsMatchesOutsideRecentCandidateWindow() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    var items = [historyItem(title: "Needle Archive", text: "target", lastCopiedAt: 1)]
    items += (2...502).map { index in
      historyItem(title: "Recent Noise \(index)", text: "unrelated", lastCopiedAt: TimeInterval(index))
    }
    _ = try database.importLegacyHistoryItems(items)

    let page = try database.search(ArchiveSearchRequest(
      query: "nedle",
      mode: .fuzzy,
      limit: 10,
      candidateLimit: 10
    ))

    XCTAssertEqual(itemTitles(page.items), ["Needle Archive"])
  }

  @MainActor
  func testImportsLegacyTextItemWithMetadataPinHashesAndSearchDocument() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    let item = historyItem(
      title: "Pinned note",
      contents: [content(.string, "hello archive".data(using: .utf8)!)]
    )
    item.application = "com.example.TextEditor"
    item.firstCopiedAt = Date(timeIntervalSince1970: 100)
    item.lastCopiedAt = Date(timeIntervalSince1970: 200)
    item.numberOfCopies = 7
    item.pin = "f"
    let store = RecordingLegacyHistoryStore(items: [item])

    let report = try database.importLegacyHistory(from: store)
    let snapshot = try database.archiveSnapshot()

    XCTAssertEqual(report.itemsSeen, 1)
    XCTAssertEqual(report.itemsImported, 1)
    XCTAssertEqual(report.representationsSeen, 1)
    XCTAssertEqual(report.representationsImported, 1)
    XCTAssertEqual(report.pinsImported, 1)
    XCTAssertEqual(report.searchDocumentsImported, 1)
    XCTAssertEqual(report.errorCount, 0)
    XCTAssertEqual(store.loadAllCallCount, 1)
    XCTAssertEqual(store.deleteCallCount, 0)
    XCTAssertEqual(store.deleteAllCallCount, 0)

    let archivedItem = try XCTUnwrap(snapshot.items.first)
    XCTAssertEqual(archivedItem.sourceAppBundleIdentifier, "com.example.TextEditor")
    XCTAssertEqual(archivedItem.sourceAppName, "com.example.TextEditor")
    XCTAssertEqual(archivedItem.title, "Pinned note")
    XCTAssertEqual(archivedItem.firstSeenAt, "1970-01-01T00:01:40.000Z")
    XCTAssertEqual(archivedItem.lastSeenAt, "1970-01-01T00:03:20.000Z")
    XCTAssertEqual(archivedItem.changeCount, 7)
    XCTAssertEqual(archivedItem.pinPosition, 0)
    XCTAssertEqual(archivedItem.pinKey, "f")
    XCTAssertEqual(archivedItem.pinTitle, "Pinned note")
    XCTAssertEqual(archivedItem.searchTitle, "Pinned note")
    XCTAssertEqual(archivedItem.searchText, "hello archive")
    XCTAssertNotNil(archivedItem.itemHash)

    let representation = try XCTUnwrap(archivedItem.representations.first)
    XCTAssertEqual(representation.type, NSPasteboard.PasteboardType.string.rawValue)
    XCTAssertEqual(representation.value, "hello archive".data(using: .utf8))
    XCTAssertEqual(representation.size, 13)
    XCTAssertNotNil(representation.payloadHash)
    XCTAssertEqual(representation.storageKind, .inline)
    XCTAssertNil(representation.relativePath)
  }

  @MainActor
  func testImportsRTFHTMLImageAndFileURLRepresentations() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    let rtfData = try XCTUnwrap(NSAttributedString(string: "rich text").rtf(
      from: NSRange(location: 0, length: 9),
      documentAttributes: [:]
    ))
    let htmlData = try XCTUnwrap("<strong>web text</strong>".data(using: .utf8))
    let imageData = try XCTUnwrap(imageData())
    let fileURLData = URL(fileURLWithPath: "/tmp/archive.txt").dataRepresentation
    let item = historyItem(
      title: "Mixed item",
      contents: [
        content(.rtf, rtfData),
        content(.html, htmlData),
        content(.png, imageData),
        content(.fileURL, fileURLData),
      ]
    )

    let report = try database.importLegacyHistoryItems([item])
    let archivedItem = try XCTUnwrap(database.archiveSnapshot().items.first)

    XCTAssertEqual(report.itemsImported, 1)
    XCTAssertEqual(report.representationsImported, 4)
    XCTAssertEqual(report.errorCount, 0)
    XCTAssertEqual(Set(archivedItem.representations.map(\.type)), Set([
      NSPasteboard.PasteboardType.rtf.rawValue,
      NSPasteboard.PasteboardType.html.rawValue,
      NSPasteboard.PasteboardType.png.rawValue,
      NSPasteboard.PasteboardType.fileURL.rawValue,
    ]))
    XCTAssertEqual(representation(.rtf, in: archivedItem)?.value, rtfData)
    XCTAssertEqual(representation(.html, in: archivedItem)?.value, htmlData)
    XCTAssertEqual(representation(.png, in: archivedItem)?.value, imageData)
    XCTAssertEqual(representation(.fileURL, in: archivedItem)?.value, fileURLData)
    XCTAssertTrue(archivedItem.representations.allSatisfy { $0.payloadHash != nil })
  }

  @MainActor
  func testImportSkipsLegacyItemsWithPrivacyPasteboardMarkers() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    let markerItems = NSPasteboard.PasteboardType.privacyMarkerTypes.enumerated().map { index, type in
      historyItem(
        title: "Ignored marker \(index)",
        contents: [
          content(.string, Data("secret \(index)".utf8)),
          content(type, Data()),
        ]
      )
    }
    let keptItem = historyItem(title: "Kept", contents: [content(.string, Data("kept".utf8))])

    let report = try database.importLegacyHistoryItems(markerItems + [keptItem])
    let snapshot = try database.archiveSnapshot()

    XCTAssertEqual(report.itemsSeen, 4)
    XCTAssertEqual(report.itemsImported, 1)
    XCTAssertEqual(report.representationsSeen, 7)
    XCTAssertEqual(report.representationsImported, 1)
    XCTAssertEqual(report.errorCount, 0)
    XCTAssertEqual(itemTitles(snapshot.items), ["Kept"])
    XCTAssertTrue(snapshot.items.flatMap(\.representations).allSatisfy { representation in
      !NSPasteboard.PasteboardType.privacyMarkerTypes.contains(NSPasteboard.PasteboardType(representation.type))
    })
  }

  @MainActor
  func testImportSkipsLegacyItemsFromIgnoredApplications() throws {
    Defaults[.ignoredApps] = ["com.example.SecretApp"]
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    let ignoredItem = historyItem(title: "Secret", contents: [content(.string, Data("secret".utf8))])
    ignoredItem.application = "com.example.SecretApp"
    let keptItem = historyItem(title: "Kept", contents: [content(.string, Data("kept".utf8))])
    keptItem.application = "com.example.Editor"

    let report = try database.importLegacyHistoryItems([ignoredItem, keptItem])
    let snapshot = try database.archiveSnapshot()

    XCTAssertEqual(report.itemsSeen, 2)
    XCTAssertEqual(report.itemsImported, 1)
    XCTAssertEqual(report.representationsSeen, 2)
    XCTAssertEqual(report.representationsImported, 1)
    XCTAssertEqual(itemTitles(snapshot.items), ["Kept"])
  }

  @MainActor
  func testImportAppliesValidIgnoreRegexpsAfterInvalidSavedRule() throws {
    Defaults[.ignoreRegexp] = ["[", "^private 🔑$"]
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    let ignored = historyItem(title: "Secret", contents: [content(.string, Data("private 🔑".utf8))])
    let kept = historyItem(title: "Kept", contents: [content(.string, Data("public".utf8))])

    let report = try database.importLegacyHistoryItems([ignored, kept])
    let snapshot = try database.archiveSnapshot()

    XCTAssertEqual(report.itemsSeen, 2)
    XCTAssertEqual(report.itemsImported, 1)
    XCTAssertEqual(report.errorCount, 0)
    XCTAssertEqual(itemTitles(snapshot.items), ["Kept"])
  }

  @MainActor
  func testImportSkipsLegacyItemsWithIgnoredPasteboardTypes() throws {
    let ignoredType = NSPasteboard.PasteboardType(rawValue: "org.maccy.SecretType")
    Defaults[.ignoredPasteboardTypes] = [ignoredType.rawValue]
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    let ignoredItem = historyItem(
      title: "Ignored type",
      contents: [
        content(.string, Data("secret".utf8)),
        content(ignoredType, Data("marker".utf8)),
      ]
    )
    let keptItem = historyItem(title: "Kept", contents: [content(.string, Data("kept".utf8))])

    let report = try database.importLegacyHistoryItems([ignoredItem, keptItem])
    let snapshot = try database.archiveSnapshot()

    XCTAssertEqual(report.itemsSeen, 2)
    XCTAssertEqual(report.itemsImported, 1)
    XCTAssertEqual(report.representationsSeen, 3)
    XCTAssertEqual(report.representationsImported, 1)
    XCTAssertEqual(itemTitles(snapshot.items), ["Kept"])
  }

  @MainActor
  func testImportDropsDisabledRepresentationsAndSourceMetadataBeforeArchiving() throws {
    Defaults[.enabledPasteboardTypes] = [.string, .source]
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    let item = historyItem(
      title: "Mixed",
      contents: [
        content(.string, Data("kept".utf8)),
        content(.png, Data("image".utf8)),
        content(.source, Data("ai.buildwithpi.ravenvoice".utf8)),
      ]
    )

    let report = try database.importLegacyHistoryItems([item])
    let archivedItem = try XCTUnwrap(database.archiveSnapshot().items.first)

    XCTAssertEqual(report.itemsImported, 1)
    XCTAssertEqual(report.representationsSeen, 3)
    XCTAssertEqual(report.representationsImported, 1)
    XCTAssertEqual(archivedItem.representations.map(\.type), [NSPasteboard.PasteboardType.string.rawValue])
    XCTAssertEqual(archivedItem.searchText, "kept")
  }

  @MainActor
  func testImportReportsNilContentErrorsWithoutDroppingLegacyRows() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    let item = historyItem(
      title: "Partial item",
      contents: [
        HistoryItemContent(type: NSPasteboard.PasteboardType.string.rawValue, value: nil),
        content(.html, "<p>kept</p>".data(using: .utf8)!),
      ]
    )
    let store = RecordingLegacyHistoryStore(items: [item])

    let report = try database.importLegacyHistory(from: store)
    let snapshot = try database.archiveSnapshot()

    XCTAssertEqual(report.itemsSeen, 1)
    XCTAssertEqual(report.itemsImported, 1)
    XCTAssertEqual(report.representationsSeen, 2)
    XCTAssertEqual(report.representationsImported, 1)
    XCTAssertEqual(report.errorCount, 1)
    XCTAssertEqual(report.errors.first?.contentIndex, 0)
    XCTAssertEqual(snapshot.itemCount, 1)
    XCTAssertEqual(snapshot.representationCount, 1)
    XCTAssertEqual(store.items.count, 1)
    XCTAssertEqual(store.deleteCallCount, 0)
    XCTAssertEqual(store.deleteAllCallCount, 0)
  }

  @MainActor
  func testRecentPagesUseStableKeysetCursorWhileNewRowsExist() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    try database.importLegacyHistoryItems([
      historyItem(title: "Oldest", text: "oldest", lastCopiedAt: 100),
      historyItem(title: "Middle", text: "middle", lastCopiedAt: 200),
      historyItem(title: "Newest", text: "newest", lastCopiedAt: 300),
    ])

    let firstPage = try database.firstRecentPage(limit: 2)
    let cursor = try XCTUnwrap(firstPage.nextCursor)
    try database.importLegacyHistoryItems([
      historyItem(title: "Newer", text: "newer", lastCopiedAt: 400),
      historyItem(title: "Same Time New ID", text: "same", lastCopiedAt: 200),
    ])

    let nextPage = try database.recentPage(after: cursor, limit: 2)

    XCTAssertEqual(itemTitles(firstPage.items), ["Newest", "Middle"])
    XCTAssertTrue(firstPage.hasMore)
    XCTAssertEqual(itemTitles(nextPage.items), ["Oldest"])
    XCTAssertFalse(nextPage.hasMore)
    XCTAssertEqual(nextPage.items.first?.representations.count, 1)
  }

  @MainActor
  func testArchiveBrowsingFiltersPinsAndRecentRowsBeforeCursorPaging() throws {
    Defaults[.enabledPasteboardTypes] = Set(StorageType.all.types)
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    _ = try database.importLegacyHistoryItems([
      historyItem(title: "Old Image", contents: [content(.heic, Data([1]))], lastCopiedAt: 100),
      historyItem(
        title: "New Image", contents: [content(.png, Data([2])), content(.tiff, Data([3]))], lastCopiedAt: 200
      ),
      historyItem(
        title: "File", contents: [content(.fileURL, Data("file:///tmp/archive-test.txt".utf8))], lastCopiedAt: 300
      ),
      historyItem(title: "Rich Text", contents: [content(.html, Data("<p>Text</p>".utf8))], lastCopiedAt: 400),
      historyItem(title: "Pinned Text", text: "pin", lastCopiedAt: 500, pin: "t"),
      historyItem(title: "Pinned Image", contents: [content(.jpeg, Data([4]))], lastCopiedAt: 600, pin: "i"),
    ])
    let store = ArchivePopupHistoryStore(database: database)
    let firstPage = try store.loadInitialPage(limit: 1, contentFilter: .images)
    let cursor = try XCTUnwrap(firstPage.nextRecentCursor)
    let secondPage = try store.loadMoreRecentRows(after: cursor, limit: 1, contentFilter: .images)

    XCTAssertEqual(firstPage.rows.map(\.title), ["Pinned Image", "New Image"])
    XCTAssertEqual(secondPage.rows.map(\.title), ["Old Image"])
    XCTAssertNil(secondPage.nextCursor)
    XCTAssertEqual(try store.loadInitialPage(limit: 1, contentFilter: .files).rows.map(\.title), ["File"])
    XCTAssertEqual(
      try store.loadInitialPage(limit: 1, contentFilter: .text).rows.map(\.title), ["Pinned Text", "Rich Text"]
    )
  }

  @MainActor
  func testPinnedItemsAreLoadedSeparatelyFromRecentUnpinnedItems() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    try database.importLegacyHistoryItems([
      historyItem(title: "Pinned", text: "pinned", lastCopiedAt: 300, pin: "p"),
      historyItem(title: "Recent", text: "recent", lastCopiedAt: 200),
      historyItem(title: "Deleted Recent", text: "deleted", lastCopiedAt: 500),
      historyItem(title: "Deleted Pinned", text: "deleted pinned", lastCopiedAt: 400, pin: "r"),
    ])
    let snapshot = try database.archiveSnapshot()
    try database.softDeleteItem(id: itemID(titled: "Deleted Recent", in: snapshot))
    try database.softDeleteItem(id: itemID(titled: "Deleted Pinned", in: snapshot))

    let pinnedItems = try database.pinnedItems()
    let recentPage = try database.firstRecentPage(limit: 10)

    XCTAssertEqual(itemTitles(pinnedItems), ["Pinned"])
    XCTAssertEqual(pinnedItems.first?.pinKey, "p")
    XCTAssertEqual(itemTitles(recentPage.items), ["Recent"])
    XCTAssertFalse(recentPage.hasMore)
  }

  func testRecentPageQueryPlanUsesRecentIndex() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))

    let plan = try database.recentPageQueryPlan()

    XCTAssertTrue(
      plan.contains { $0.contains("clipboard_items_recent_not_deleted_index") },
      plan.joined(separator: "\n")
    )
  }

  @MainActor
  func testArchivePopupHistoryStoreLoadsPinnedAndFirstRecentPage() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    try database.importLegacyHistoryItems([
      historyItem(title: "Pinned", text: "pinned", lastCopiedAt: 300, pin: "p"),
      historyItem(title: "Older", text: "older", lastCopiedAt: 100),
      historyItem(title: "Newest", text: "newest", lastCopiedAt: 200),
    ])
    let store = ArchivePopupHistoryStore(database: database)

    let page = try store.loadInitialRows(recentLimit: 1)

    XCTAssertEqual(page.pinnedRows.map(\.title), ["Pinned"])
    XCTAssertEqual(page.recentRows.map(\.title), ["Newest"])
    XCTAssertEqual(page.rows.count, 2)
    XCTAssertEqual(page.pinnedRows.first?.source, .archive(id: 1))
    XCTAssertEqual(page.pinnedRows.first?.pin, "p")
    XCTAssertEqual(page.recentRows.first?.contents, [
      PopupHistoryRowContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        size: 6,
        hasPayload: true
      )
    ])
  }

  @MainActor
  func testArchivePopupHistoryStoreReturnsUniqueAssignedPins() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    _ = try database.importLegacyHistoryItems([
      historyItem(title: "First", text: "first", lastCopiedAt: 400, pin: "b"),
      historyItem(title: "Duplicate", text: "duplicate", lastCopiedAt: 300, pin: "b"),
      historyItem(title: "Second", text: "second", lastCopiedAt: 200, pin: "c"),
      historyItem(title: "Unpinned", text: "unpinned", lastCopiedAt: 100),
    ])
    let store = ArchivePopupHistoryStore(database: database)

    XCTAssertEqual(try store.assignedPins(), ["b", "c"])
  }

  @MainActor
  func testArchivePopupHistoryStoreReturnsEmptyAssignedPins() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    _ = try database.importLegacyHistoryItems([
      historyItem(title: "Unpinned", text: "unpinned", lastCopiedAt: 100),
    ])
    let store = ArchivePopupHistoryStore(database: database)

    XCTAssertEqual(try store.assignedPins(), [])
  }

  @MainActor
  func testArchivePopupHistoryStoreLoadsMoreRecentRowsAfterInitialCursor() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    try database.importLegacyHistoryItems([
      historyItem(title: "Oldest", text: "oldest", lastCopiedAt: 100),
      historyItem(title: "Middle", text: "middle", lastCopiedAt: 200),
      historyItem(title: "Newest", text: "newest", lastCopiedAt: 300),
    ])
    let store = ArchivePopupHistoryStore(database: database)
    let firstPage = try store.loadInitialRows(recentLimit: 2)
    let cursor = try XCTUnwrap(firstPage.nextRecentCursor)

    let nextPage = try store.loadMoreRecentRows(after: cursor, limit: 2)

    XCTAssertEqual(firstPage.recentRows.map(\.title), ["Newest", "Middle"])
    XCTAssertEqual(nextPage.rows.map(\.title), ["Oldest"])
    XCTAssertNil(nextPage.nextCursor)
  }

  @MainActor
  func testArchivePopupHistoryStoreMaterializesPayloadForSelection() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    try database.importLegacyHistoryItems([
      historyItem(title: "Materialized", text: "payload", lastCopiedAt: 200, pin: "m"),
    ])
    let store = ArchivePopupHistoryStore(database: database)
    let row = try XCTUnwrap(store.loadInitialRows(recentLimit: 1).pinnedRows.first)

    let item = try store.materialize(row)

    XCTAssertEqual(item.title, "Materialized")
    XCTAssertEqual(item.text, "payload")
    XCTAssertEqual(item.pin, "m")
    XCTAssertEqual(item.numberOfCopies, 1)
    XCTAssertEqual(item.firstCopiedAt, Date(timeIntervalSince1970: 199))
    XCTAssertEqual(item.lastCopiedAt, Date(timeIntervalSince1970: 200))
  }

  @MainActor
  func testArchivePopupHistoryStoreUpsertsLiveCopyAndReloadsFromArchive() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    let store = ArchivePopupHistoryStore(database: database)
    let item = historyItem(title: "Live", text: "live text", lastCopiedAt: 200)

    let result = try XCTUnwrap(store.upsert(item, replacingArchiveItemID: nil))
    let reloaded = try store.loadInitialRows(recentLimit: 10)
    let materialized = try store.materialize(result.row)

    XCTAssertTrue(result.inserted)
    XCTAssertEqual(reloaded.recentRows.map(\.title), ["Live"])
    XCTAssertEqual(materialized.text, "live text")
    XCTAssertEqual(try database.archiveSnapshot().itemCount, 1)
  }

  @MainActor
  func testMarkedDictationCopyArchivesTextOnceWithWriterAttribution() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let reader = Clipboard(pasteboard: board, frontmostApplication: { .current })
    let store = ArchivePopupHistoryStore(database: try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite")))
    Defaults[.enabledPasteboardTypes] = [.string]
    Defaults[.ignoredApps] = []
    Defaults[.ignoreAllAppsExceptListed] = false
    Defaults[.ignoreRegexp] = []
    let writer = "ai.buildwithpi.ravenvoice"
    let text = "Synthetic dictation — Å"
    reader.onNewCopy { item in
      do { _ = try store.upsert(item, replacingArchiveItemID: nil) } catch { XCTFail("Archive write: \(error)") }
    }
    func publish(marked: Bool) {
      let item = NSPasteboardItem()
      item.setString(text, forType: .string)
      if marked { item.setString(writer, forType: .source) }
      board.clearContents()
      XCTAssertTrue(board.writeObjects([item]))
      reader.checkForChangesInPasteboard()
    }

    publish(marked: true)
    let first = try XCTUnwrap(store.loadInitialRows(recentLimit: 5).recentRows.first)
    let saved = try store.materialize(first)
    XCTAssertEqual(saved.application, writer)
    XCTAssertEqual(saved.text, text)
    XCTAssertEqual(saved.contents.map(\.type), [NSPasteboard.PasteboardType.string.rawValue])

    publish(marked: false)
    let rows = try store.loadInitialRows(recentLimit: 5).recentRows
    XCTAssertEqual(rows.map(\.id), [first.id])
    XCTAssertEqual(rows.first?.numberOfCopies, 2)
  }

  @MainActor
  func testArchivePopupHistoryStoreUpdatesDuplicateLiveCopyByHash() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    let store = ArchivePopupHistoryStore(database: database)
    let first = historyItem(title: "First", text: "same", lastCopiedAt: 100)
    let second = historyItem(title: "Second", text: "same", lastCopiedAt: 200)

    let firstResult = try XCTUnwrap(store.upsert(first, replacingArchiveItemID: nil))
    let secondResult = try XCTUnwrap(store.upsert(second, replacingArchiveItemID: nil))
    let rows = try store.loadInitialRows(recentLimit: 10).recentRows

    XCTAssertTrue(firstResult.inserted)
    XCTAssertFalse(secondResult.inserted)
    XCTAssertEqual(firstResult.row.id, secondResult.row.id)
    XCTAssertEqual(rows.map(\.title), ["First"])
    XCTAssertEqual(rows.first?.numberOfCopies, 2)
    XCTAssertEqual(rows.first?.lastCopiedAt, Date(timeIntervalSince1970: 200))
    XCTAssertEqual(try database.archiveSnapshot().itemCount, 1)
  }

  @MainActor
  func testUpsertLiveHistoryItemReusesOrderedRepresentationsAndRepairsMissingExternalPayload() throws {
    Defaults[.enabledPasteboardTypes] = [.string, .png]
    let databaseURL = tempDirectory.appending(path: "Archive.sqlite")
    let payloadStore = ArchivePayloadStore(rootDirectory: tempDirectory.appending(path: "Payloads"))
    let database = try ArchiveDatabase.open(
      at: databaseURL,
      payloadStore: payloadStore,
      inlinePayloadThresholdBytes: 4
    )
    let queue = try DatabaseQueue(path: databaseURL.path)
    func representationIDs() throws -> [Int64] {
      try queue.read { try Int64.fetchAll($0, sql: "SELECT id FROM clipboard_representations ORDER BY id") }
    }

    let text = Data("text".utf8)
    let image = Data(repeating: 0xA5, count: 32)
    let first = historyItem(title: "First", contents: [content(.string, text), content(.png, image)], lastCopiedAt: 100)
    let inserted = try XCTUnwrap(database.upsertLiveHistoryItem(first))
    let originalIDs = try representationIDs()
    let path = try XCTUnwrap(inserted.item.representations.last?.relativePath)
    try FileManager.default.removeItem(at: payloadStore.rootDirectory.appending(path: path))

    let repeated = try XCTUnwrap(database.upsertLiveHistoryItem(first, replacingItemID: inserted.item.id))
    XCTAssertFalse(repeated.inserted)
    XCTAssertEqual(repeated.item.representations.map(\.value), [Data(), Data()])
    XCTAssertEqual(repeated.item.representations.map(\.size), [text.count, image.count])
    XCTAssertEqual(try representationIDs(), originalIDs)
    XCTAssertEqual(try payloadStore.read(relativePath: path), image)

    let reversed = historyItem(title: "Reversed", contents: [content(.png, image), content(.string, text)])
    let reordered = try XCTUnwrap(database.upsertLiveHistoryItem(reversed))
    XCTAssertFalse(reordered.inserted)
    XCTAssertEqual(reordered.item.id, inserted.item.id)
    XCTAssertEqual(reordered.item.itemHash, inserted.item.itemHash)
    XCTAssertNotEqual(try representationIDs(), originalIDs)
    let reversedTypes: [NSPasteboard.PasteboardType] = [.png, .string]
    XCTAssertEqual(reordered.item.representations.map(\.type), reversedTypes.map(\.rawValue))
    XCTAssertEqual(try database.item(id: inserted.item.id)?.representations.map(\.value), [image, text])
  }

  @MainActor
  func testHistoryArchiveCaptureTrimsRecentWindowWithoutLosingReplacementOrPaging() async throws {
    let savedLimit = Defaults[.popupRecentPageSize]
    let savedSortBy = Defaults[.sortBy]
    let savedChangeCount = Clipboard.shared.changeCount
    defer {
      Defaults[.popupRecentPageSize] = savedLimit
      Defaults[.sortBy] = savedSortBy
      Clipboard.shared.changeCount = savedChangeCount
    }
    Defaults[.popupRecentPageSize] = 2
    Defaults[.sortBy] = .firstCopiedAt
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    try database.importLegacyHistoryItems([historyItem(title: "Pinned", text: "pin", lastCopiedAt: 10, pin: "p")])
    let store = ArchivePopupHistoryStore(database: database)
    let history = History(historyStore: RecordingLegacyHistoryStore(items: []), popupHistoryStore: store)
    try await history.load()

    Clipboard.shared.changeCount = 100
    history.add(historyItem(title: "First", text: "first", lastCopiedAt: 100))
    let firstID = try itemID(titled: "First", in: database.archiveSnapshot())
    Clipboard.shared.changeCount = 200
    history.add(historyItem(title: "Second", text: "second", lastCopiedAt: 200))
    Clipboard.shared.changeCount = 300
    let third = historyItem(title: "Third", text: "third", lastCopiedAt: 300)
    third.firstCopiedAt = Date(timeIntervalSince1970: 1)
    history.add(third)
    XCTAssertEqual(history.unpinnedItems.map(\.title), ["Second", "Third"])
    XCTAssertEqual(history.pinnedItems.map(\.title), ["Pinned"])
    XCTAssertTrue(history.hasMoreRecentRows)

    Clipboard.shared.changeCount = 400
    let modified = historyItem(title: "Updated", contents: [
      content(.string, Data("updated".utf8)),
      content(.modified, Data("100".utf8))
    ], lastCopiedAt: 400)
    history.add(modified)
    XCTAssertEqual(history.unpinnedItems.map(\.title), ["First", "Third"])
    XCTAssertEqual(try database.item(id: firstID)?.representations.first?.value, Data("updated".utf8))
    XCTAssertEqual(try database.archiveSnapshot().itemCount, 4)

    let loadedMore = await history.loadMoreRecentRows()
    XCTAssertTrue(loadedMore)
    XCTAssertEqual(Set(history.unpinnedItems.map(\.title)), ["First", "Second", "Third"])
    XCTAssertEqual(history.pinnedItems.map(\.title), ["Pinned"])
  }

  @MainActor
  func testHistoryAddWritesArchiveStoreWithoutLegacyInsert() async throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    let store = ArchivePopupHistoryStore(database: database)
    let legacyStore = RecordingLegacyHistoryStore(items: [])
    let history = History(historyStore: legacyStore, popupHistoryStore: store)

    history.add(historyItem(title: "Live", text: "live text", lastCopiedAt: 200))
    try await history.load()

    XCTAssertEqual(legacyStore.insertCallCount, 0)
    XCTAssertEqual(history.items.map(\.title), ["Live"])
    XCTAssertEqual(try database.archiveSnapshot().itemCount, 1)
  }

  @MainActor
  func testHistoryDuplicateReplacementCleansPreviewResourcesAndSurvivesReload() async throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    let store = ArchivePopupHistoryStore(database: database)
    let legacyStore = RecordingLegacyHistoryStore(items: [])
    let first = historyItem(title: "First", text: "same", lastCopiedAt: 100, pin: "p")
    first.application = "com.example.First"
    try database.importLegacyHistoryItems([first])
    let history = History(historyStore: legacyStore, popupHistoryStore: store)
    try await history.load()
    let removedDecorator = try XCTUnwrap(history.items.first)
    removedDecorator.thumbnailImage = NSImage(size: NSSize(width: 1, height: 1))
    removedDecorator.previewImage = NSImage(size: NSSize(width: 1, height: 1))

    let second = historyItem(title: "Second", text: "same", lastCopiedAt: 200)
    second.application = "com.example.Second"
    history.add(second)

    XCTAssertNil(removedDecorator.thumbnailImage)
    XCTAssertNil(removedDecorator.previewImage)
    let replacement = try XCTUnwrap(history.items.first)
    XCTAssertFalse(replacement === removedDecorator)
    XCTAssertEqual(replacement.id, removedDecorator.id)

    let reloadedHistory = History(historyStore: legacyStore, popupHistoryStore: store)
    try await reloadedHistory.load()
    let reloadedDecorator = try XCTUnwrap(reloadedHistory.items.first)
    let reloadedItem = try reloadedDecorator.materializeForAction()
    XCTAssertEqual(reloadedHistory.items.count, 1)
    XCTAssertEqual(reloadedItem.firstCopiedAt, Date(timeIntervalSince1970: 99))
    XCTAssertEqual(reloadedItem.lastCopiedAt, Date(timeIntervalSince1970: 200))
    XCTAssertEqual(reloadedItem.numberOfCopies, 2)
    XCTAssertEqual(reloadedItem.pin, "p")
    XCTAssertEqual(reloadedItem.title, "First")
    XCTAssertEqual(reloadedItem.application, "com.example.First")
  }

  @MainActor
  func testArchivePopupHistoryStoreDeletesVisibleRows() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    try database.importLegacyHistoryItems([
      historyItem(title: "Delete me", text: "delete", lastCopiedAt: 200),
      historyItem(title: "Keep me", text: "keep", lastCopiedAt: 100),
    ])
    let store = ArchivePopupHistoryStore(database: database)
    let row = try XCTUnwrap(store.loadInitialRows(recentLimit: 10).recentRows.first)

    try store.delete(row)

    XCTAssertEqual(try database.firstRecentPage(limit: 10).items.map(\.title), ["Keep me"])
    XCTAssertNotNil(try database.archiveSnapshot().items.first { $0.title == "Delete me" }?.deletedAt)
  }

  @MainActor
  func testArchivePopupHistoryStorePinsAndUnpinsVisibleRows() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    try database.importLegacyHistoryItems([
      historyItem(title: "Pin me", text: "pin", lastCopiedAt: 200),
    ])
    let store = ArchivePopupHistoryStore(database: database)
    let row = try XCTUnwrap(store.loadInitialRows(recentLimit: 10).recentRows.first)

    try store.setPin(row, pin: "p")
    XCTAssertEqual(try database.pinnedItems().compactMap(\.pinKey), ["p"])
    XCTAssertEqual(try database.firstRecentPage(limit: 10).items, [])

    try store.setPin(row, pin: nil)
    XCTAssertEqual(try database.pinnedItems(), [])
    XCTAssertEqual(try database.firstRecentPage(limit: 10).items.map(\.title), ["Pin me"])
  }

  @MainActor
  func testArchivePopupHistoryStoreDeletesUnpinnedRowsForClear() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    _ = try database.importLegacyHistoryItems([
      historyItem(title: "Pinned", text: "pinned", lastCopiedAt: 300, pin: "p"),
      historyItem(title: "Recent", text: "recent", lastCopiedAt: 200),
      historyItem(title: "Older", text: "older", lastCopiedAt: 100),
    ])
    let store = ArchivePopupHistoryStore(database: database)

    try store.deleteUnpinned()

    XCTAssertEqual(try database.pinnedItems().map(\.title), ["Pinned"])
    XCTAssertEqual(try database.firstRecentPage(limit: 10).items, [])
    let snapshot = try database.archiveSnapshot()
    XCTAssertNil(snapshot.items.first { $0.title == "Pinned" }?.deletedAt)
    XCTAssertNotNil(snapshot.items.first { $0.title == "Recent" }?.deletedAt)
    XCTAssertNotNil(snapshot.items.first { $0.title == "Older" }?.deletedAt)
  }

  @MainActor
  func testArchivePopupHistoryStoreDeletesAllRowsForClearAll() throws {
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))
    _ = try database.importLegacyHistoryItems([
      historyItem(title: "Pinned", text: "pinned", lastCopiedAt: 300, pin: "p"),
      historyItem(title: "Recent", text: "recent", lastCopiedAt: 200),
    ])
    let store = ArchivePopupHistoryStore(database: database)

    try store.deleteAll()

    XCTAssertEqual(try database.pinnedItems(), [])
    XCTAssertEqual(try database.firstRecentPage(limit: 10).items, [])
    XCTAssertTrue(try database.archiveSnapshot().items.allSatisfy { $0.deletedAt != nil })
  }

  @MainActor
  func testOldMaccyImporterReadsCoreDataStorageAndImportsArchiveRows() throws {
    let oldStoreURL = tempDirectory.appending(path: "Storage.sqlite")
    let firstCopiedAt = Date(timeIntervalSince1970: 100)
    let lastCopiedAt = Date(timeIntervalSince1970: 200)
    try writeOldMaccyStore(
      at: oldStoreURL,
      title: "Old Item",
      application: "com.example.Old",
      firstCopiedAt: firstCopiedAt,
      lastCopiedAt: lastCopiedAt,
      numberOfCopies: 3,
      pin: "b",
      contents: [(NSPasteboard.PasteboardType.string.rawValue, Data("old text".utf8))]
    )
    let database = try ArchiveDatabase.open(at: tempDirectory.appending(path: "Archive.sqlite"))

    let report = try OldMaccyHistoryImporter().importHistory(from: oldStoreURL, into: database)
    let item = try XCTUnwrap(database.archiveSnapshot().items.first)

    XCTAssertEqual(report.itemsImported, 1)
    XCTAssertEqual(report.representationsImported, 1)
    XCTAssertEqual(item.title, "Old Item")
    XCTAssertEqual(item.sourceAppBundleIdentifier, "com.example.Old")
    XCTAssertEqual(item.changeCount, 3)
    XCTAssertEqual(item.pinKey, "b")
    XCTAssertEqual(item.representations.first?.type, NSPasteboard.PasteboardType.string.rawValue)
    XCTAssertEqual(item.representations.first?.value, Data("old text".utf8))
  }

  @MainActor
  func testPortableArchiveExportCopiesDatabaseManifestAndPayloads() throws {
    let databaseURL = tempDirectory.appending(path: "Archive.sqlite")
    let payloadStore = ArchivePayloadStore(rootDirectory: tempDirectory.appending(path: "Payloads"))
    let database = try ArchiveDatabase.open(
      at: databaseURL,
      payloadStore: payloadStore,
      inlinePayloadThresholdBytes: 1
    )
    _ = try database.importLegacyHistoryItems([
      historyItem(title: "Exported", contents: [content(.string, Data("external payload".utf8))]),
    ])
    let destinationURL = tempDirectory.appending(path: "Portable.maccyarchive")

    let exportedURL = try ArchivePortableExporter().export(
      database: database,
      databaseURL: databaseURL,
      payloadStore: payloadStore,
      to: destinationURL,
      now: Date(timeIntervalSince1970: 1)
    )

    XCTAssertEqual(exportedURL, destinationURL)
    XCTAssertTrue(FileManager.default.fileExists(atPath: destinationURL.appending(path: "Archive.sqlite").path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: destinationURL.appending(path: "Payloads").path))
    XCTAssertEqual(try payloadFileCount(in: destinationURL.appending(path: "Payloads")), 1)

    let manifestData = try Data(contentsOf: destinationURL.appending(path: "manifest.json"))
    let manifest = try JSONDecoder().decode(ArchivePortableManifest.self, from: manifestData)
    XCTAssertEqual(manifest.formatVersion, 1)
    XCTAssertEqual(manifest.databaseFilename, "Archive.sqlite")
    XCTAssertEqual(manifest.payloadsDirectory, "Payloads")
    XCTAssertEqual(manifest.payloadFileCount, 1)
  }

  private func writeOldMaccyStore(
    at url: URL,
    title: String,
    application: String,
    firstCopiedAt: Date,
    lastCopiedAt: Date,
    numberOfCopies: Int,
    pin: String?,
    contents: [(String, Data)]
  ) throws {
    let model = oldMaccyManagedObjectModel()
    let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
    try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url)
    let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
    context.persistentStoreCoordinator = coordinator

    let itemEntity = try XCTUnwrap(model.entitiesByName["HistoryItem"])
    let contentEntity = try XCTUnwrap(model.entitiesByName["HistoryItemContent"])
    let item = NSManagedObject(entity: itemEntity, insertInto: context)
    item.setValue(application, forKey: "application")
    item.setValue(firstCopiedAt, forKey: "firstCopiedAt")
    item.setValue(lastCopiedAt, forKey: "lastCopiedAt")
    item.setValue(numberOfCopies, forKey: "numberOfCopies")
    item.setValue(pin, forKey: "pin")
    item.setValue(title, forKey: "title")

    for (type, value) in contents {
      let content = NSManagedObject(entity: contentEntity, insertInto: context)
      content.setValue(type, forKey: "type")
      content.setValue(value, forKey: "value")
      content.setValue(item, forKey: "item")
    }

    try context.save()
  }

  private func oldMaccyManagedObjectModel() -> NSManagedObjectModel {
    let itemEntity = NSEntityDescription()
    itemEntity.name = "HistoryItem"
    itemEntity.managedObjectClassName = "NSManagedObject"

    let contentEntity = NSEntityDescription()
    contentEntity.name = "HistoryItemContent"
    contentEntity.managedObjectClassName = "NSManagedObject"

    let application = attribute("application", type: .stringAttributeType, optional: true)
    let firstCopiedAt = attribute("firstCopiedAt", type: .dateAttributeType)
    let lastCopiedAt = attribute("lastCopiedAt", type: .dateAttributeType)
    let numberOfCopies = attribute("numberOfCopies", type: .integer64AttributeType)
    let pin = attribute("pin", type: .stringAttributeType, optional: true)
    let title = attribute("title", type: .stringAttributeType, optional: true)
    let type = attribute("type", type: .stringAttributeType, optional: true)
    let value = attribute("value", type: .binaryDataAttributeType, optional: true)

    let itemContents = NSRelationshipDescription()
    itemContents.name = "contents"
    itemContents.destinationEntity = contentEntity
    itemContents.minCount = 0
    itemContents.maxCount = 0
    itemContents.deleteRule = .cascadeDeleteRule
    itemContents.isOptional = true

    let contentItem = NSRelationshipDescription()
    contentItem.name = "item"
    contentItem.destinationEntity = itemEntity
    contentItem.minCount = 0
    contentItem.maxCount = 1
    contentItem.deleteRule = .nullifyDeleteRule
    contentItem.isOptional = true

    itemContents.inverseRelationship = contentItem
    contentItem.inverseRelationship = itemContents

    itemEntity.properties = [application, firstCopiedAt, lastCopiedAt, numberOfCopies, pin, title, itemContents]
    contentEntity.properties = [type, value, contentItem]

    let model = NSManagedObjectModel()
    model.entities = [itemEntity, contentEntity]
    return model
  }

  private func attribute(
    _ name: String,
    type: NSAttributeType,
    optional: Bool = false
  ) -> NSAttributeDescription {
    let attribute = NSAttributeDescription()
    attribute.name = name
    attribute.attributeType = type
    attribute.isOptional = optional
    return attribute
  }

  private func historyItem(
    title: String,
    contents: [HistoryItemContent],
    lastCopiedAt: TimeInterval? = nil,
    pin: String? = nil
  ) -> HistoryItem {
    let item = HistoryItem(contents: contents)
    item.title = title
    if let lastCopiedAt {
      item.firstCopiedAt = Date(timeIntervalSince1970: lastCopiedAt - 1)
      item.lastCopiedAt = Date(timeIntervalSince1970: lastCopiedAt)
    }
    item.pin = pin
    return item
  }

  private func historyItem(
    title: String,
    text: String,
    lastCopiedAt: TimeInterval,
    pin: String? = nil
  ) -> HistoryItem {
    let item = historyItem(
      title: title,
      contents: [content(.string, Data(text.utf8))]
    )
    item.firstCopiedAt = Date(timeIntervalSince1970: lastCopiedAt - 1)
    item.lastCopiedAt = Date(timeIntervalSince1970: lastCopiedAt)
    item.pin = pin
    return item
  }

  private func itemTitles(_ items: [ArchiveItemSnapshot]) -> [String] {
    items.map { $0.title ?? "" }
  }

  private func itemID(titled title: String, in snapshot: ArchiveSnapshot) throws -> Int64 {
    try XCTUnwrap(snapshot.items.first { $0.title == title }?.id)
  }

  private func content(_ type: NSPasteboard.PasteboardType, _ value: Data) -> HistoryItemContent {
    HistoryItemContent(type: type.rawValue, value: value)
  }

  private func payloadFileCount(in directory: URL) throws -> Int {
    guard let enumerator = FileManager.default.enumerator(
      at: directory,
      includingPropertiesForKeys: [.isDirectoryKey]
    ) else {
      return 0
    }

    var count = 0
    for case let fileURL as URL in enumerator {
      let values = try fileURL.resourceValues(forKeys: [.isDirectoryKey])
      if values.isDirectory == false {
        count += 1
      }
    }
    return count
  }

  private func imageData() -> Data? {
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: 2,
      pixelsHigh: 2,
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    )
    return rep?.representation(using: .png, properties: [:])
  }

  private func representation(
    _ type: NSPasteboard.PasteboardType,
    in item: ArchiveItemSnapshot
  ) -> ArchiveRepresentationSnapshot? {
    item.representations.first { $0.type == type.rawValue }
  }
}

@MainActor
private final class RecordingLegacyHistoryStore: LegacyHistoryStore {
  private(set) var items: [HistoryItem]
  private(set) var loadAllCallCount = 0
  private(set) var insertCallCount = 0
  private(set) var deleteCallCount = 0
  private(set) var deleteAllCallCount = 0

  init(items: [HistoryItem]) {
    self.items = items
  }

  func loadAll() throws -> [HistoryItem] {
    loadAllCallCount += 1
    return items
  }

  func assignedPins() throws -> Set<String> {
    Set(items.compactMap(\.pin))
  }

  func loadDuplicateCandidates(for item: HistoryItem) throws -> [HistoryItem] {
    items.filter { $0 !== item }
  }

  func insert(_ item: HistoryItem) throws {
    insertCallCount += 1
    items.append(item)
  }

  func delete(_ item: HistoryItem) throws {
    deleteCallCount += 1
    items.removeAll { $0 === item }
  }

  func deleteUnpinned() throws {
    items.removeAll { $0.pin == nil }
  }

  func deleteAll() throws {
    deleteAllCallCount += 1
    items.removeAll()
  }

  func countItems() throws -> Int {
    items.count
  }

  func countContents() throws -> Int {
    items.reduce(0) { $0 + $1.contents.count }
  }
}

@MainActor
final class ArchiveSearchRankingTests: XCTestCase {
  // Compact table rows keep ranking fixtures readable.
  private typealias Fixture = (title: String, text: String, copied: TimeInterval) // swiftlint:disable:this large_tuple
  private var directory: URL!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory.appending(path: "MaccyRanking-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try FileManager.default.removeItem(at: directory)
  }

  func testExactWordsBeatPrefixesAndInitialsWithoutShortQueryTypos() throws {
    let database = try makeDatabase([
      ("cat alpha tiger", "first payload", 1),
      ("catalog", "second payload", 100),
      ("cut", "third payload", 200),
      ("clipboard app tool", "fourth payload", 300)
    ])

    let results = try search("cat", in: database)

    XCTAssertEqual(Array(results.prefix(2)), ["cat alpha tiger", "catalog"])
    XCTAssertFalse(results.contains("cut"))
  }

  func testTypoThresholdsDependOnQueryWordLength() throws {
    let database = try makeDatabase([
      ("abxd", "one typo", 1),
      ("abxdxfg", "two typos in seven characters", 2),
      ("abxdxfgh", "two typos in eight characters", 3)
    ])

    XCTAssertTrue(try search("abcd", in: database).contains("abxd"))
    XCTAssertFalse(try search("abcf", in: database).contains("abxd"))
    XCTAssertFalse(try search("abcdefg", in: database).contains("abxdxfg"))
    XCTAssertTrue(try search("abcdefgh", in: database).contains("abxdxfgh"))
  }

  func testPhraseAndOrderedProximityBeatRecency() throws {
    let database = try makeDatabase([
      ("red apple", "one", 1),
      ("red ripe apple", "two", 100),
      ("red several unrelated words apple", "three", 200),
      ("apple red", "four", 300)
    ])

    XCTAssertEqual(try search("red apple", in: database), [
      "red apple", "red ripe apple", "red several unrelated words apple", "apple red"
    ])
  }

  func testTitleWinsEqualBodyMatchAndRecencyBreaksRemainingTies() throws {
    let database = try makeDatabase([
      ("build deploy", "old payload", 1),
      ("Body match", "build deploy", 100),
      ("needle", "older payload", 200),
      ("needle", "newer payload", 300)
    ])
    XCTAssertEqual(try search("build deploy", in: database), ["build deploy", "Body match"])

    let page = try database.search(ArchiveSearchRequest(query: "needle", mode: .fuzzy, limit: 10))
    XCTAssertEqual(page.items.count, 2)
    XCTAssertGreaterThan(page.items[0].lastSeenAt, page.items[1].lastSeenAt)
  }

  func testFieldBoundaryDoesNotCreateExactPhrase() throws {
    let database = try makeDatabase([
      ("red apple", "unrelated payload", 1),
      ("red", "apple", 100)
    ])

    XCTAssertEqual(try search("red apple", in: database), ["red apple", "red"])
  }

  func testIndexedCandidatesFindOldShortPrefixesAndDeepBodyMatches() throws {
    var entries: [Fixture] = [
      ("abacus target", "old payload", 1),
      ("Deep document", String(repeating: "padding ", count: 2_000) + "deepneedle finaltarget", 2)
    ]
    entries += (3...505).map { ("Recent noise \($0)", "unrelated \($0)", TimeInterval($0)) }
    let database = try makeDatabase(entries)

    XCTAssertEqual(try search("ab", in: database, candidateLimit: 10), ["abacus target"])
    XCTAssertEqual(try search("deepneedle", in: database, candidateLimit: 10), ["Deep document"])
  }

  func testPrefixQueryQuotesFTSOperators() throws {
    let database = try makeDatabase([("OR instruction", "synthetic payload", 1)])
    XCTAssertEqual(try search("OR", in: database), ["OR instruction"])
  }

  func testRepresentativeQueriesPlaceKnownItemFirst() throws {
    let database = try makeDatabase([
      ("Search Guide", "clipboard instructions", 1),
      ("Searxh Guide", "newer typo", 100),
      ("Archive Notes", "archived instructions", 2),
      ("Résumé Draft", "career document", 3),
      ("Network Latency Report", "timing analysis", 4),
      ("Network severe latency", "newer report", 200),
      ("cat alpha tiger", "exact word example", 5),
      ("catalog", "newer prefix example", 300)
    ])
    let judgments = [
      ("search", "Search Guide"), ("seacrh", "Search Guide"),
      ("arch", "Archive Notes"), ("resume", "Résumé Draft"),
      ("network latency", "Network Latency Report"), ("cat", "cat alpha tiger")
    ]
    var reciprocalRanks: [Double] = []
    for (query, expected) in judgments {
      let results = try search(query, in: database)
      XCTAssertEqual(results.first, expected, "Query: \(query)")
      reciprocalRanks.append(results.firstIndex(of: expected).map { 1 / Double($0 + 1) } ?? 0)
    }
    let meanReciprocalRank = reciprocalRanks.reduce(0, +) / Double(judgments.count)
    XCTAssertEqual(meanReciprocalRank, 1)
    print("Synthetic known-item ranking: MRR@10=\(meanReciprocalRank), queries=\(judgments.count)")
  }

  private func makeDatabase(_ entries: [Fixture]) throws -> ArchiveDatabase {
    let database = try ArchiveDatabase.open(
      at: directory.appending(path: "Archive.sqlite"),
      payloadStore: ArchivePayloadStore(rootDirectory: directory.appending(path: "Payloads"))
    )
    let items = entries.map { title, text, timestamp in
      let item = HistoryItem(contents: [
        HistoryItemContent(type: NSPasteboard.PasteboardType.string.rawValue, value: Data(text.utf8))
      ])
      item.title = title
      item.firstCopiedAt = Date(timeIntervalSince1970: timestamp)
      item.lastCopiedAt = item.firstCopiedAt
      return item
    }
    _ = try database.importLegacyHistoryItems(items)
    return database
  }

  private func search(_ query: String, in database: ArchiveDatabase, candidateLimit: Int = 500) throws -> [String] {
    try database.search(ArchiveSearchRequest(
      query: query, mode: .fuzzy, limit: 10, candidateLimit: candidateLimit
    )).items.compactMap(\.title)
  }
}
