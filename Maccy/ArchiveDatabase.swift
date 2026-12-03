import AppKit
import CryptoKit
import Defaults
import Foundation
import GRDB

struct ArchiveDatabaseHealth: Equatable {
  let journalMode: String
  let synchronousMode: Int
  let foreignKeysEnabled: Bool
  let busyTimeoutMilliseconds: Int
  let autoVacuumMode: Int
  let fts5Available: Bool
  let schemaTables: [String]

  var canReadSchema: Bool {
    let requiredTables = [
      "source_apps",
      "clipboard_items",
      "clipboard_representations",
      "clipboard_search_documents",
      "clipboard_search_docs",
      "clipboard_search_trigrams",
      "pins",
      "tombstones",
    ]

    return requiredTables.allSatisfy(schemaTables.contains)
  }
}

struct ArchiveStorageUsage: Sendable {
  let itemCount: Int
  let databaseBytes: Int64
  let payloadBytes: Int64
  var totalBytes: Int64 { databaseBytes + payloadBytes }
}

struct ArchiveImportError: Equatable {
  let itemIndex: Int
  let contentIndex: Int?
  let reason: String
}

struct ArchiveImportReport: Equatable {
  var itemsSeen: Int
  var itemsImported = 0
  var representationsSeen = 0
  var representationsImported = 0
  var pinsImported = 0
  var searchDocumentsImported = 0
  var errors: [ArchiveImportError] = []

  var errorCount: Int { errors.count }
}

struct ArchiveLiveWriteResult: Equatable {
  let item: ArchiveItemSnapshot
  let inserted: Bool
}

struct ArchiveRecentPageCursor: Equatable {
  let lastCopiedAt: String
  let id: Int64
}

struct ArchiveRecentPage: Equatable {
  let items: [ArchiveItemSnapshot]
  let nextCursor: ArchiveRecentPageCursor?

  var hasMore: Bool { nextCursor != nil }
}

enum ArchiveSearchMode: Equatable, Sendable {
  case exact
  case prefix
  case fuzzy
  case regexp
  case mixed
}

private struct ArchiveFuzzyRank: Comparable {
  let tier: Int
  let typoCost: Double
  let proximity: Int
  let fieldPriority: Int

  static func < (lhs: Self, rhs: Self) -> Bool {
    (lhs.tier, lhs.typoCost, lhs.proximity, lhs.fieldPriority) <
      (rhs.tier, rhs.typoCost, rhs.proximity, rhs.fieldPriority)
  }
}

private struct ArchiveFuzzyTokenMatch: Comparable {
  let tier: Int
  let typoCost: Double

  static func < (lhs: Self, rhs: Self) -> Bool {
    (lhs.tier, lhs.typoCost) < (rhs.tier, rhs.typoCost)
  }
}

enum ArchiveContentFilter: Hashable, Sendable {
  case all
  case text
  case images
  case files

  private var pasteboardTypes: [NSPasteboard.PasteboardType] {
    switch self {
    case .all: []
    case .text: StorageType.text.types
    case .images: StorageType.images.types
    case .files: StorageType.files.types
    }
  }

  fileprivate var sqlPredicate: String {
    guard self != .all else { return "" }
    let placeholders = Array(repeating: "?", count: pasteboardTypes.count).joined(separator: ", ")
    return """
      AND EXISTS (
        SELECT 1 FROM clipboard_representations
        WHERE clipboard_representations.item_id = clipboard_items.id
          AND clipboard_representations.type IN (\(placeholders))
      )
      """
  }

  fileprivate var sqlArguments: StatementArguments {
    StatementArguments(pasteboardTypes.map(\.rawValue))
  }
}

struct ArchiveSearchRequest: Equatable, Sendable {
  let query: String
  let mode: ArchiveSearchMode
  let limit: Int
  let offset: Int
  let candidateLimit: Int
  let contentFilter: ArchiveContentFilter

  init(
    query: String,
    mode: ArchiveSearchMode,
    limit: Int,
    offset: Int = 0,
    candidateLimit: Int = 500,
    contentFilter: ArchiveContentFilter = .all
  ) {
    self.query = query
    self.mode = mode
    self.limit = limit
    self.offset = offset
    self.candidateLimit = candidateLimit
    self.contentFilter = contentFilter
  }
}

enum ArchiveTextCacheScope: Equatable, Sendable {
  case recentCount(Int)
  case recentAge(TimeInterval)
  case all
}

struct ArchiveTextCacheUsage: Equatable, Sendable {
  let itemCount: Int
  let estimatedBytes: Int64
}

struct ArchiveSearchPage: Equatable, Sendable {
  let items: [ArchiveItemSnapshot]
  let nextOffset: Int?

  var hasMore: Bool { nextOffset != nil }
}

struct ArchiveSnapshot: Equatable {
  let items: [ArchiveItemSnapshot]

  var itemCount: Int { items.count }
  var representationCount: Int { items.reduce(0) { $0 + $1.representations.count } }
  var pinCount: Int { items.filter { $0.pinPosition != nil }.count }
  var searchDocumentCount: Int { items.filter { $0.searchTitle != nil || $0.searchText != nil }.count }
}

struct ArchiveMaintenanceReport: Equatable {
  var expiredRepresentationsDeleted = 0
  var countLimitedItemsSoftDeleted = 0
  var expiredItemsSoftDeleted = 0
  var tombstonedItemsPhysicallyDeleted = 0
  var externalPayloadsDeleted: [ArchivePayloadFile] = []
  var incrementalVacuumPagesRequested = 0

  var didChangeArchive: Bool {
    expiredRepresentationsDeleted > 0 ||
      countLimitedItemsSoftDeleted > 0 ||
      expiredItemsSoftDeleted > 0 ||
      tombstonedItemsPhysicallyDeleted > 0 ||
      !externalPayloadsDeleted.isEmpty
  }
}

struct ArchiveTombstoneSnapshot: Equatable, FetchableRecord {
  let entityKind: String
  let entityID: String
  let reason: String?
  let createdAt: String

  init(row: Row) throws {
    entityKind = row["entity_kind"]
    entityID = row["entity_id"]
    reason = row["reason"]
    createdAt = row["created_at"]
  }
}

enum ArchiveRetentionPolicy: String, CaseIterable, Identifiable, CustomStringConvertible, Defaults.Serializable {
  case sevenDays
  case thirtyDays
  case oneYear
  case forever

  var id: Self { self }

  var description: String {
    switch self {
    case .sevenDays:
      return "7 days"
    case .thirtyDays:
      return "30 days"
    case .oneYear:
      return "1 year"
    case .forever:
      return "Forever"
    }
  }

  func cutoffDate(now: Date) -> Date? {
    switch self {
    case .sevenDays:
      return Calendar.current.date(byAdding: .day, value: -7, to: now)
    case .thirtyDays:
      return Calendar.current.date(byAdding: .day, value: -30, to: now)
    case .oneYear:
      return Calendar.current.date(byAdding: .year, value: -1, to: now)
    case .forever:
      return nil
    }
  }
}

enum ArchiveRetentionContentCategory: String, CaseIterable, Identifiable {
  case plainText
  case richTextAndWebContent
  case images
  case files
  case otherUnknownBinary

  var id: Self { self }

  var label: String {
    switch self {
    case .plainText:
      return "Plain text"
    case .richTextAndWebContent:
      return "Rich text & web content"
    case .images:
      return "Images"
    case .files:
      return "Files"
    case .otherUnknownBinary:
      return "Other / unknown binary"
    }
  }

  static func category(forPasteboardType type: String) -> ArchiveRetentionContentCategory {
    switch NSPasteboard.PasteboardType(type) {
    case .string:
      return .plainText
    case .rtf, .html:
      return .richTextAndWebContent
    case .png, .tiff, .jpeg, .heic:
      return .images
    case .fileURL:
      return .files
    default:
      return .otherUnknownBinary
    }
  }
}

struct ArchiveRetentionConfiguration: Equatable {
  var plainText: ArchiveRetentionPolicy
  var richTextAndWebContent: ArchiveRetentionPolicy
  var images: ArchiveRetentionPolicy
  var files: ArchiveRetentionPolicy
  var otherUnknownBinary: ArchiveRetentionPolicy
  var tombstones: ArchiveRetentionPolicy
  var maximumItemCount: Int?
  var vacuumPageCount: Int

  init(
    plainText: ArchiveRetentionPolicy = .forever,
    richTextAndWebContent: ArchiveRetentionPolicy = .thirtyDays,
    images: ArchiveRetentionPolicy = .sevenDays,
    files: ArchiveRetentionPolicy = .thirtyDays,
    otherUnknownBinary: ArchiveRetentionPolicy = .sevenDays,
    tombstones: ArchiveRetentionPolicy = .thirtyDays,
    maximumItemCount: Int? = nil,
    vacuumPageCount: Int = 16
  ) {
    self.plainText = plainText
    self.richTextAndWebContent = richTextAndWebContent
    self.images = images
    self.files = files
    self.otherUnknownBinary = otherUnknownBinary
    self.tombstones = tombstones
    self.maximumItemCount = maximumItemCount
    self.vacuumPageCount = vacuumPageCount
  }

  static var defaults: ArchiveRetentionConfiguration {
    ArchiveRetentionConfiguration(
      plainText: Defaults[.archivePlainTextRetention],
      richTextAndWebContent: Defaults[.archiveRichTextAndWebContentRetention],
      images: Defaults[.archiveImageRetention],
      files: Defaults[.archiveFileRetention],
      otherUnknownBinary: Defaults[.archiveOtherUnknownBinaryRetention],
      tombstones: Defaults[.archiveTombstoneRetention],
      maximumItemCount: Defaults[.archiveMaximumItemCount] > 0 ? Defaults[.archiveMaximumItemCount] : nil,
      vacuumPageCount: Defaults[.archiveIncrementalVacuumPageCount]
    )
  }

  func policy(for category: ArchiveRetentionContentCategory) -> ArchiveRetentionPolicy {
    switch category {
    case .plainText:
      return plainText
    case .richTextAndWebContent:
      return richTextAndWebContent
    case .images:
      return images
    case .files:
      return files
    case .otherUnknownBinary:
      return otherUnknownBinary
    }
  }

  func policy(forPasteboardType type: String) -> ArchiveRetentionPolicy {
    policy(for: ArchiveRetentionContentCategory.category(forPasteboardType: type))
  }
}

struct ArchiveItemSnapshot: Equatable, FetchableRecord, Sendable {
  let id: Int64
  let sourceAppBundleIdentifier: String?
  let sourceAppName: String?
  let itemHash: String?
  let title: String?
  let firstSeenAt: String
  let lastSeenAt: String
  let changeCount: Int
  let deletedAt: String?
  let pinPosition: Int?
  let pinKey: String?
  let pinTitle: String?
  let searchTitle: String?
  let searchText: String?
  var representations: [ArchiveRepresentationSnapshot]

  init(row: Row) throws {
    id = row["id"]
    sourceAppBundleIdentifier = row["source_app_bundle_identifier"]
    sourceAppName = row["source_app_name"]
    itemHash = row["item_hash"]
    title = row["title"]
    firstSeenAt = row["first_seen_at"]
    lastSeenAt = row["last_seen_at"]
    changeCount = row["change_count"]
    deletedAt = row["deleted_at"]
    pinPosition = row["pin_position"]
    pinKey = row["pin_key"]
    pinTitle = row["pin_title"]
    searchTitle = row["search_title"]
    searchText = row["search_text"]
    representations = []
  }
}

enum ArchivePayloadStorageKind: String, Hashable, Sendable {
  case inline
  case external
}

enum ArchivePayloadStoreError: LocalizedError, Equatable {
  case missingExternalPath(type: String)
  case missingExternalFile(relativePath: String)

  var errorDescription: String? {
    switch self {
    case .missingExternalPath(let type):
      return "External payload path is missing for \(type)"
    case .missingExternalFile(let relativePath):
      return "External payload file is missing at \(relativePath)"
    }
  }
}

struct ArchiveRepresentationSnapshot: Equatable, FetchableRecord, Sendable {
  let itemID: Int64
  let type: String
  let value: Data
  let size: Int
  let payloadHash: String?
  let storageKind: ArchivePayloadStorageKind
  let relativePath: String?
  let isJPEGFileURL: Bool?

  var hasPayload: Bool {
    payloadHash != nil || relativePath != nil || !value.isEmpty || size == 0
  }

  init(row: Row) throws {
    itemID = row["item_id"]
    type = row["type"]
    value = row["value"]
    size = row["size"]
    payloadHash = row["payload_hash"]
    storageKind = ArchivePayloadStorageKind(rawValue: row["storage_kind"] ?? "") ?? .inline
    relativePath = row["relative_path"]
    isJPEGFileURL = row.hasColumn("is_jpeg_file_url") ? row["is_jpeg_file_url"] : nil
    #if DEBUG
    if storageKind == .inline {
      UIPerformanceProbe.shared?.recordArchiveBytes(value.count)
    }
    #endif
  }

  init(
    itemID: Int64,
    type: String,
    value: Data,
    size: Int,
    payloadHash: String?,
    storageKind: ArchivePayloadStorageKind,
    relativePath: String?
  ) {
    self.itemID = itemID
    self.type = type
    self.value = value
    self.size = size
    self.payloadHash = payloadHash
    self.storageKind = storageKind
    self.relativePath = relativePath
    isJPEGFileURL = nil
  }

  func resolvingPayload(with payloadStore: ArchivePayloadStore) throws -> ArchiveRepresentationSnapshot {
    guard storageKind == .external else { return self }
    guard let relativePath else {
      throw ArchivePayloadStoreError.missingExternalPath(type: type)
    }

    return ArchiveRepresentationSnapshot(
      itemID: itemID,
      type: type,
      value: try payloadStore.read(relativePath: relativePath),
      size: size,
      payloadHash: payloadHash,
      storageKind: storageKind,
      relativePath: relativePath
    )
  }
}

struct ArchiveExternalPayload: Equatable {
  let hash: String
  let byteCount: Int
  let relativePath: String
}

struct ArchivePayloadFile: Equatable {
  let relativePath: String
  let byteCount: Int
}

private let defaultArchiveDirectory: URL = {
  #if DEBUG
  if TestingEnvironment.isEnabled {
    return TestingEnvironment.runDirectory
  }
  #endif
  return URL.applicationSupportDirectory.appending(path: "Maccy")
}()

struct ArchivePayloadStore: Sendable {
  static let defaultRootDirectory = defaultArchiveDirectory.appending(path: "Payloads")

  let rootDirectory: URL

  init(rootDirectory: URL = Self.defaultRootDirectory) {
    self.rootDirectory = rootDirectory
  }

  func write(_ data: Data) throws -> ArchiveExternalPayload {
    try write(data, hash: Self.payloadHash(for: data))
  }

  fileprivate func write(_ data: Data, hash: String) throws -> ArchiveExternalPayload {
    let relativePath = Self.relativePath(forHash: hash)
    let fileURL = fileURL(forRelativePath: relativePath)

    if !FileManager.default.fileExists(atPath: fileURL.path) {
      try writeAtomically(data, to: fileURL)
    }

    return ArchiveExternalPayload(hash: hash, byteCount: data.count, relativePath: relativePath)
  }

  func read(relativePath: String) throws -> Data {
    let fileURL = fileURL(forRelativePath: relativePath)
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      throw ArchivePayloadStoreError.missingExternalFile(relativePath: relativePath)
    }

    let data = try Data(contentsOf: fileURL)
    #if DEBUG
    UIPerformanceProbe.shared?.recordArchiveBytes(data.count)
    #endif
    return data
  }

  func files() throws -> [ArchivePayloadFile] {
    guard FileManager.default.fileExists(atPath: rootDirectory.path) else { return [] }
    guard let enumerator = FileManager.default.enumerator(
      at: rootDirectory,
      includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey]
    ) else { return [] }

    var files: [ArchivePayloadFile] = []
    for case let fileURL as URL in enumerator {
      let values = try fileURL.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
      guard values.isDirectory == false, let relativePath = relativePath(for: fileURL) else { continue }
      files.append(ArchivePayloadFile(relativePath: relativePath, byteCount: values.fileSize ?? 0))
    }

    return files.sorted { $0.relativePath < $1.relativePath }
  }

  func delete(relativePath: String) throws {
    let fileURL = fileURL(forRelativePath: relativePath)
    guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
    try FileManager.default.removeItem(at: fileURL)
  }

  func removeEmptyDirectories() throws {
    guard FileManager.default.fileExists(atPath: rootDirectory.path) else { return }
    guard let enumerator = FileManager.default.enumerator(
      at: rootDirectory,
      includingPropertiesForKeys: [.isDirectoryKey]
    ) else { return }

    let directories = try enumerator.compactMap { item -> URL? in
      guard let directoryURL = item as? URL else { return nil }
      let values = try directoryURL.resourceValues(forKeys: [.isDirectoryKey])
      return values.isDirectory == true ? directoryURL : nil
    }

    for directoryURL in directories.sorted(by: { $0.path.count > $1.path.count }) {
      if try FileManager.default.contentsOfDirectory(atPath: directoryURL.path).isEmpty {
        try FileManager.default.removeItem(at: directoryURL)
      }
    }
  }

  func fileURL(forRelativePath relativePath: String) -> URL {
    rootDirectory.appending(path: relativePath)
  }

  static func relativePath(forHash hash: String) -> String {
    "\(hash.prefix(2))/\(hash)"
  }

  static func payloadHash(for data: Data) -> String {
    Data(SHA256.hash(data: data)).map { String(format: "%02x", $0) }.joined()
  }

  private func writeAtomically(_ data: Data, to fileURL: URL) throws {
    try FileManager.default.createDirectory(
      at: fileURL.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    let temporaryURL = fileURL.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).tmp")
    try data.write(to: temporaryURL, options: .atomic)
    do {
      try FileManager.default.moveItem(at: temporaryURL, to: fileURL)
    } catch let error as CocoaError where error.code == .fileWriteFileExists {
      try? FileManager.default.removeItem(at: temporaryURL)
    } catch {
      try? FileManager.default.removeItem(at: temporaryURL)
      throw error
    }
  }

  private func relativePath(for fileURL: URL) -> String? {
    let rootPath = rootDirectory.standardizedFileURL.path
    let filePath = fileURL.standardizedFileURL.path
    guard filePath.hasPrefix("\(rootPath)/") else { return nil }
    return String(filePath.dropFirst(rootPath.count + 1))
  }
}

enum OldMaccyHistoryImporterError: LocalizedError, Equatable {
  case missingStore(URL)
  case invalidStore(URL, String)

  var errorDescription: String? {
    switch self {
    case .missingStore(let url):
      return "Old Maccy history store not found at \(url.path)"
    case .invalidStore(let url, let reason):
      return "Could not read old Maccy history store at \(url.path): \(reason)"
    }
  }
}

struct OldMaccyHistoryImporter {
  @MainActor
  func importHistory(from sqliteURL: URL, into database: ArchiveDatabase) throws -> ArchiveImportReport {
    try database.importLegacyHistoryItems(loadItems(from: sqliteURL))
  }

  @MainActor
  func loadItems(from sqliteURL: URL) throws -> [HistoryItem] {
    guard FileManager.default.fileExists(atPath: sqliteURL.path) else {
      throw OldMaccyHistoryImporterError.missingStore(sqliteURL)
    }

    do {
      var configuration = Configuration()
      configuration.readonly = true
      let queue = try DatabaseQueue(path: sqliteURL.path, configuration: configuration)
      let rows = try queue.read { db in
        try OldMaccyItemRow.fetchAll(db, sql: Self.itemsSQL)
      }
      let contentRows = try queue.read { db in
        try OldMaccyContentRow.fetchAll(db, sql: Self.contentsSQL)
      }
      let contentsByItemID = Dictionary(grouping: contentRows, by: \.itemID)

      return rows.map { row in
        let contents = contentsByItemID[row.id, default: []].compactMap { contentRow -> HistoryItemContent? in
          guard let type = contentRow.type else { return nil }
          return HistoryItemContent(type: type, value: contentRow.value)
        }
        let item = HistoryItem(contents: contents)
        item.application = row.application
        item.firstCopiedAt = row.firstCopiedAt.map(Self.coreDataDate) ?? Date()
        item.lastCopiedAt = row.lastCopiedAt.map(Self.coreDataDate) ?? item.firstCopiedAt
        item.numberOfCopies = max(row.numberOfCopies ?? 1, 1)
        item.pin = row.pin?.isEmpty == true ? nil : row.pin
        item.title = row.title ?? ""
        return item
      }
    } catch let error as OldMaccyHistoryImporterError {
      throw error
    } catch {
      throw OldMaccyHistoryImporterError.invalidStore(sqliteURL, error.localizedDescription)
    }
  }

  private static let itemsSQL = """
    SELECT
      Z_PK AS id,
      ZAPPLICATION AS application,
      ZFIRSTCOPIEDAT AS firstCopiedAt,
      ZLASTCOPIEDAT AS lastCopiedAt,
      ZNUMBEROFCOPIES AS numberOfCopies,
      ZPIN AS pin,
      ZTITLE AS title
    FROM ZHISTORYITEM
    ORDER BY Z_PK
  """

  private static let contentsSQL = """
    SELECT
      ZITEM AS itemID,
      ZTYPE AS type,
      ZVALUE AS value
    FROM ZHISTORYITEMCONTENT
    ORDER BY Z_PK
  """

  private static func coreDataDate(_ timestamp: Double) -> Date {
    Date(timeIntervalSinceReferenceDate: timestamp)
  }
}

private struct OldMaccyItemRow: FetchableRecord {
  let id: Int64
  let application: String?
  let firstCopiedAt: Double?
  let lastCopiedAt: Double?
  let numberOfCopies: Int?
  let pin: String?
  let title: String?

  init(row: Row) throws {
    id = row["id"]
    application = row["application"]
    firstCopiedAt = row["firstCopiedAt"]
    lastCopiedAt = row["lastCopiedAt"]
    numberOfCopies = row["numberOfCopies"]
    pin = row["pin"]
    title = row["title"]
  }
}

private struct OldMaccyContentRow: FetchableRecord {
  let itemID: Int64
  let type: String?
  let value: Data?

  init(row: Row) throws {
    itemID = row["itemID"]
    type = row["type"]
    value = row["value"]
  }
}

struct ArchivePortableManifest: Codable, Equatable {
  let formatVersion: Int
  let exportedAt: String
  let databaseFilename: String
  let payloadsDirectory: String
  let payloadFileCount: Int
}

enum ArchivePortableExporterError: LocalizedError, Equatable {
  case missingDatabase(URL)

  var errorDescription: String? {
    switch self {
    case .missingDatabase(let url):
      return "Archive database not found at \(url.path)"
    }
  }
}

struct ArchivePortableExporter {
  static let fileExtension = "maccyarchive"

  private let fileManager: FileManager

  init(fileManager: FileManager = .default) {
    self.fileManager = fileManager
  }

  func export(
    database: ArchiveDatabase,
    databaseURL: URL,
    payloadStore: ArchivePayloadStore,
    to destinationURL: URL,
    now: Date = Date()
  ) throws -> URL {
    try database.checkpointForPortableExport()

    guard fileManager.fileExists(atPath: databaseURL.path) else {
      throw ArchivePortableExporterError.missingDatabase(databaseURL)
    }

    let stagingURL = fileManager.temporaryDirectory
      .appending(path: "MaccyArchiveExport-\(UUID().uuidString)")
    let exportedDatabaseURL = stagingURL.appending(path: "Archive.sqlite")
    let exportedPayloadsURL = stagingURL.appending(path: "Payloads")
    let payloadFileCount = (try? payloadStore.files().count) ?? 0
    let manifest = ArchivePortableManifest(
      formatVersion: 1,
      exportedAt: Self.timestampFormatter.string(from: now),
      databaseFilename: exportedDatabaseURL.lastPathComponent,
      payloadsDirectory: exportedPayloadsURL.lastPathComponent,
      payloadFileCount: payloadFileCount
    )

    do {
      try fileManager.createDirectory(at: stagingURL, withIntermediateDirectories: true)
      try fileManager.copyItem(at: databaseURL, to: exportedDatabaseURL)
      if fileManager.fileExists(atPath: payloadStore.rootDirectory.path) {
        try fileManager.copyItem(at: payloadStore.rootDirectory, to: exportedPayloadsURL)
      } else {
        try fileManager.createDirectory(at: exportedPayloadsURL, withIntermediateDirectories: true)
      }
      try JSONEncoder.prettyPrinted.encode(manifest).write(to: stagingURL.appending(path: "manifest.json"))

      if fileManager.fileExists(atPath: destinationURL.path) {
        try fileManager.removeItem(at: destinationURL)
      }
      try fileManager.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
      try fileManager.moveItem(at: stagingURL, to: destinationURL)
      return destinationURL
    } catch {
      try? fileManager.removeItem(at: stagingURL)
      throw error
    }
  }

  static func defaultArchiveName(now: Date = Date()) -> String {
    "Maccy Archive \(filenameDateFormatter.string(from: now)).\(fileExtension)"
  }

  private static let timestampFormatter: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    return formatter
  }()

  private static let filenameDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
    return formatter
  }()
}

private extension JSONEncoder {
  static var prettyPrinted: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return encoder
  }
}

private struct SearchDocumentRow: FetchableRecord {
  let itemID: Int64
  let title: String?
  let text: String?

  init(itemID: Int64, title: String?, text: String?) {
    self.itemID = itemID
    self.title = title
    self.text = text
  }

  init(row: Row) throws {
    itemID = row["item_id"]
    title = row["title"]
    text = row["text"]
  }
}

private struct RetentionRepresentationRow: FetchableRecord {
  let representationID: Int64
  let itemID: Int64
  let type: String
  let lastSeenAt: String

  init(row: Row) throws {
    representationID = row["representation_id"]
    itemID = row["item_id"]
    type = row["type"]
    lastSeenAt = row["last_seen_at"]
  }
}

enum ArchiveDatabaseFeature {
  static let disableLaunchArgument = "--disable-archive-database"
  static let disableEnvironmentVariable = "MACCY_ARCHIVE_DATABASE_DISABLED"

  static var isEnabled: Bool {
    isEnabled(arguments: CommandLine.arguments, environment: ProcessInfo.processInfo.environment)
  }

  static func isEnabled(arguments: [String], environment: [String: String]) -> Bool {
    !arguments.contains(disableLaunchArgument) &&
      environment[disableEnvironmentVariable] != "1"
  }
}

final class ArchiveMaintenanceScheduler {
  private let queue: DispatchQueue
  private let lock = NSLock()
  private var timer: DispatchSourceTimer?
  private var isRunning = false

  init(queue: DispatchQueue = DispatchQueue(label: "org.p0deje.Maccy.archive-maintenance", qos: .utility)) {
    self.queue = queue
  }

  var isScheduled: Bool {
    lock.lock()
    defer { lock.unlock() }
    return timer != nil
  }

  deinit {
    stop()
  }

  func start(
    interval: TimeInterval,
    leeway: TimeInterval = 60,
    operation: @escaping () -> Void
  ) {
    let intervalMilliseconds = max(Int(interval * 1000), 1)
    let leewayMilliseconds = max(Int(leeway * 1000), 0)
    let repeating = DispatchTimeInterval.milliseconds(intervalMilliseconds)
    let newTimer = DispatchSource.makeTimerSource(queue: queue)
    newTimer.schedule(
      deadline: .now() + repeating,
      repeating: repeating,
      leeway: .milliseconds(leewayMilliseconds)
    )
    newTimer.setEventHandler { [weak self] in
      _ = self?.runOnceIfIdle(operation)
    }

    stop()
    lock.lock()
    timer = newTimer
    lock.unlock()
    newTimer.resume()
  }

  func stop() {
    lock.lock()
    let activeTimer = timer
    timer = nil
    lock.unlock()
    activeTimer?.cancel()
  }

  @discardableResult
  func runOnceIfIdle(_ operation: () throws -> Void) rethrows -> Bool {
    lock.lock()
    guard !isRunning else {
      lock.unlock()
      return false
    }
    isRunning = true
    lock.unlock()

    defer {
      lock.lock()
      isRunning = false
      lock.unlock()
    }

    try operation()
    return true
  }
}

// CPU search stages also need cancellation checks between candidates. GRDB's
// async read handles cancellation of SQL on its own dedicated reader connection.
private final class ArchiveSearchCancellation: @unchecked Sendable {
  private let lock = NSLock()
  private var isCancelled = false

  func cancel() {
    lock.lock()
    defer { lock.unlock() }
    isCancelled = true
  }

  func check() throws {
    lock.lock()
    defer { lock.unlock() }
    if isCancelled { throw CancellationError() }
  }
}

final class ArchiveDatabase {
  static let defaultURL = defaultArchiveDirectory.appending(path: "Archive.sqlite")

  private let pool: DatabasePool
  private let payloadStore: ArchivePayloadStore
  private let inlinePayloadThresholdBytes: Int
  private let textSearchCache = TextSearchCache()

  private init(
    pool: DatabasePool,
    payloadStore: ArchivePayloadStore,
    inlinePayloadThresholdBytes: Int
  ) {
    self.pool = pool
    self.payloadStore = payloadStore
    self.inlinePayloadThresholdBytes = inlinePayloadThresholdBytes
  }

  static func open(
    at url: URL = defaultURL,
    payloadStore: ArchivePayloadStore = ArchivePayloadStore(),
    inlinePayloadThresholdBytes: Int = Defaults[.archiveInlinePayloadThresholdBytes]
  ) throws -> ArchiveDatabase {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )

    let pool = try DatabasePool(path: url.path, configuration: makeConfiguration())
    try pool.writeWithoutTransaction { db in
      let hasSchema = try (Int.fetchOne(db, sql: Self.schemaTableCountSQL) ?? 0) > 0
      if !hasSchema {
        try db.execute(sql: "PRAGMA auto_vacuum = INCREMENTAL")
        try db.execute(sql: "VACUUM")
      }
      _ = try String.fetchOne(db, sql: "PRAGMA journal_mode = WAL")
    }
    try makeMigrator().migrate(pool)
    return ArchiveDatabase(
      pool: pool,
      payloadStore: payloadStore,
      inlinePayloadThresholdBytes: inlinePayloadThresholdBytes
    )
  }

  // Logical file sizes, including live SQLite sidecars and deduplicated payload files.
  // Read only metadata. A missing WAL or payload directory is normal.
  func storageUsage() async throws -> ArchiveStorageUsage {
    let itemCount = try await pool.read { db in
      try Int.fetchOne(db, sql: "SELECT count(*) FROM clipboard_items WHERE deleted_at IS NULL") ?? 0
    }
    let fm = FileManager.default
    var databaseBytes: Int64 = 0
    for suffix in ["", "-wal", "-shm", "-journal"] {
      let url = URL(fileURLWithPath: pool.path + suffix)
      do {
        databaseBytes += Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
      } catch {
        let fileError = error as NSError
        guard !suffix.isEmpty, fileError.domain == NSCocoaErrorDomain,
              fileError.code == NSFileReadNoSuchFileError else { throw error }
      }
    }
    var payloadBytes: Int64 = 0
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
    let root = payloadStore.rootDirectory
    if fm.fileExists(atPath: root.path) {
      var scanError: Error?
      guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: Array(keys), errorHandler: { _, error in
        scanError = error
        return false
      }) else { throw CocoaError(.fileReadUnknown) }
      while let file = enumerator.nextObject() as? URL {
        try Task.checkCancellation()
        let values = try file.resourceValues(forKeys: keys)
        if values.isRegularFile == true { payloadBytes += Int64(values.fileSize ?? 0) }
      }
      if let scanError { throw scanError }
    }
    return ArchiveStorageUsage(itemCount: itemCount, databaseBytes: databaseBytes, payloadBytes: payloadBytes)
  }

  func healthCheck() throws -> ArchiveDatabaseHealth {
    try pool.write { db in
      let journalMode = try String.fetchOne(db, sql: "PRAGMA journal_mode")?.lowercased() ?? ""
      let synchronousMode = try Int.fetchOne(db, sql: "PRAGMA synchronous") ?? -1
      let foreignKeysEnabled = (try Int.fetchOne(db, sql: "PRAGMA foreign_keys") ?? 0) == 1
      let busyTimeoutMilliseconds = try Int.fetchOne(db, sql: "PRAGMA busy_timeout") ?? 0
      let autoVacuumMode = try Int.fetchOne(db, sql: "PRAGMA auto_vacuum") ?? 0
      let schemaTables = try String.fetchAll(db, sql: Self.schemaTablesSQL)

      return ArchiveDatabaseHealth(
        journalMode: journalMode,
        synchronousMode: synchronousMode,
        foreignKeysEnabled: foreignKeysEnabled,
        busyTimeoutMilliseconds: busyTimeoutMilliseconds,
        autoVacuumMode: autoVacuumMode,
        fts5Available: Self.checkFTS5Availability(db),
        schemaTables: schemaTables
      )
    }
  }

  @MainActor
  func importLegacyHistory(from store: LegacyHistoryStore = SwiftDataHistoryStore()) throws -> ArchiveImportReport {
    let items = try store.loadAll()
    return try importLegacyHistoryItems(items)
  }

  @MainActor
  func importLegacyHistoryItems(_ items: [HistoryItem]) throws -> ArchiveImportReport {
    var report = ArchiveImportReport(itemsSeen: items.count)
    var pinPosition = 0

    try pool.write { db in
      for (itemIndex, item) in items.enumerated() {
        report.representationsSeen += item.contents.count

        do {
          try Self.insertLegacyItem(
            item,
            itemIndex: itemIndex,
            pinPosition: &pinPosition,
            report: &report,
            payloadStore: payloadStore,
            inlinePayloadThresholdBytes: inlinePayloadThresholdBytes,
            db: db
          )
        } catch {
          report.errors.append(ArchiveImportError(
            itemIndex: itemIndex,
            contentIndex: nil,
            reason: error.localizedDescription
          ))
        }
      }
    }

    return report
  }

  @MainActor
  func upsertLiveHistoryItem(_ item: HistoryItem, replacingItemID: Int64? = nil) throws -> ArchiveLiveWriteResult? {
    guard Self.shouldImportLegacyItem(item) else { return nil }

    let archiveContents = Self.archiveableContents(from: item.contents)
      .map(\.content)
      .filter { $0.value != nil }
    guard !archiveContents.isEmpty else { return nil }

    let representations = Self.hashRepresentations(archiveContents)
    let itemHash = Self.itemHash(for: representations)
    return try pool.write { db in
      let sourceAppID = try Self.upsertSourceApp(item.application, db: db)
      let existingItemID = try replacingItemID.flatMap { id in
        try Self.visibleItemID(id: id, db: db)
      } ?? Self.visibleItemID(itemHash: itemHash, db: db)

      let itemID: Int64
      if let existingItemID {
        itemID = existingItemID
        try Self.updateClipboardItem(
          id: existingItemID,
          item: item,
          itemHash: itemHash,
          sourceAppID: sourceAppID,
          db: db
        )
      } else {
        itemID = try Self.insertClipboardItem(item, itemHash: itemHash, sourceAppID: sourceAppID, db: db)
      }

      let metadata = try representations.map { representation in
        try Self.prepareRepresentation(
          representation,
          itemID: itemID,
          payloadStore: payloadStore,
          inlinePayloadThresholdBytes: inlinePayloadThresholdBytes
        )
      }
      let canReuse = try existingItemID != nil && Self.representationsMatch(metadata, captured: representations, db: db)
      if !canReuse {
        if existingItemID != nil {
          try db.execute(sql: "DELETE FROM clipboard_representations WHERE item_id = ?", arguments: [itemID])
        }
        for (row, representation) in zip(metadata, representations) {
          try Self.insertRepresentation(row, value: representation.value, db: db)
        }
      }

      try Self.insertSearchDocument(title: item.title, contents: archiveContents, itemID: itemID, db: db)
      var summary = try ArchiveItemSnapshot.fetchOne(
        db,
        sql: "\(Self.popupArchiveItemSelectSQL) WHERE clipboard_items.id = ?",
        arguments: [itemID]
      )
      summary?.representations = metadata
      return summary.map { ArchiveLiveWriteResult(item: $0, inserted: existingItemID == nil) }
    }
  }

  func archiveSnapshot() throws -> ArchiveSnapshot {
    try pool.read { db in
      ArchiveSnapshot(items: try Self.fetchArchiveItems(
        db,
        sql: Self.archiveItemsSQL,
        payloadStore: payloadStore
      ))
    }
  }

  func firstRecentPage(limit: Int, contentFilter: ArchiveContentFilter = .all) throws -> ArchiveRecentPage {
    try fetchRecentPage(after: nil, limit: limit, contentFilter: contentFilter)
  }

  func recentPage(
    after cursor: ArchiveRecentPageCursor, limit: Int, contentFilter: ArchiveContentFilter = .all
  ) throws -> ArchiveRecentPage {
    try fetchRecentPage(after: cursor, limit: limit, contentFilter: contentFilter)
  }

  func pinnedItems(contentFilter: ArchiveContentFilter = .all) throws -> [ArchiveItemSnapshot] {
    try pool.read { db in
      try Self.fetchArchiveItems(
        db,
        sql: Self.pinnedItemsSQL(contentFilter: contentFilter),
        arguments: contentFilter.sqlArguments,
        includePayloads: false
      )
    }
  }

  func assignedPins() throws -> Set<String> {
    try pool.read { db in
      Set(try String.fetchAll(db, sql: Self.assignedPinsSQL))
    }
  }

  func item(id: Int64) throws -> ArchiveItemSnapshot? {
    try pool.read { db in
      try Self.fetchArchiveItems(
        db,
        sql: Self.archiveItemByIDSQL,
        arguments: [id],
        payloadStore: payloadStore
      ).first
    }
  }

  func imageDataForThumbnail(itemID: Int64, type: String) async throws -> Data? {
    let payloadStore = self.payloadStore
    let cancellation = ArchiveSearchCancellation()
    return try await withTaskCancellationHandler {
      try Task.checkCancellation()
      return try await pool.read { database in
        try cancellation.check()
        guard let representation = try ArchiveRepresentationSnapshot.fetchOne(
          database,
          sql: """
            SELECT item_id, type, value, size, payload_hash, storage_kind, relative_path
            FROM clipboard_representations
            WHERE item_id = ? AND type = ? AND EXISTS (
              SELECT 1 FROM clipboard_items WHERE id = item_id AND deleted_at IS NULL
            )
            ORDER BY clipboard_representations.id LIMIT 1
            """,
          arguments: [itemID, type]
        ) else { return nil }
        let data = try representation.resolvingPayload(with: payloadStore).value
        try cancellation.check()
        if type == NSPasteboard.PasteboardType.fileURL.rawValue {
          guard let url = URL(dataRepresentation: data, relativeTo: nil, isAbsolute: true),
                url.isFileURL, url.pathExtension == "jpeg" else { return nil }
          return try Data(contentsOf: url)
        }
        return data
      }
    } onCancel: {
      cancellation.cancel()
    }
  }

  func search(_ request: ArchiveSearchRequest) throws -> ArchiveSearchPage {
    try pool.read { database in
      try Self.search(request, in: database, checkCancellation: {})
    }
  }

  func searchAsync(_ request: ArchiveSearchRequest) async throws -> ArchiveSearchPage {
    let cancellation = ArchiveSearchCancellation()
    return try await withTaskCancellationHandler {
      try Task.checkCancellation()
      return try await pool.read { database in
        let page = try Self.search(request, in: database, checkCancellation: cancellation.check)
        try cancellation.check()
        var items = page.items
        try Self.attachRepresentations(to: &items, includePayloads: false, payloadStore: nil, db: database)
        return ArchiveSearchPage(items: items, nextOffset: page.nextOffset)
      }
    } onCancel: {
      cancellation.cancel()
    }
  }

  // A cold or warming scope returns no fast results; callers can continue with durable search.
  func cachedTextSearch(
    query: String, scope: ArchiveTextCacheScope, limit: Int, prefix: Bool = true
  ) async throws -> [ArchiveItemSnapshot] {
    try Task.checkCancellation()
    let limit = min(limit, 100)
    guard limit > 0, let match = Self.ftsQuery(for: query, prefix: prefix) else { return [] }
    return try await textSearchCache.run(scope: scope, archive: pool, coldResult: []) { memory, archive in
      let ids = try TextSearchCache.matchingIDs(match, limit: limit, in: memory)
      guard !ids.isEmpty else { return [] }
      let items = try Self.fetchArchiveItems(
        archive,
        sql: """
          \(Self.popupArchiveItemSelectSQL)
          WHERE clipboard_items.id IN (\(Self.placeholders(count: ids.count)))
            AND clipboard_items.deleted_at IS NULL
          """,
        arguments: StatementArguments(ids),
        includePayloads: false
      )
      let itemsByID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
      return ids.compactMap { itemsByID[$0] }
    }
  }

  func warmTextSearchCache(scope: ArchiveTextCacheScope) async throws -> ArchiveTextCacheUsage {
    try await textSearchCache.warm(scope: scope, archive: pool)
  }

  func searchResultItems(ids: [Int64]) async throws -> [ArchiveItemSnapshot] {
    guard !ids.isEmpty else { return [] }
    let cancellation = ArchiveSearchCancellation()
    let payloadStore = self.payloadStore
    return try await withTaskCancellationHandler {
      try Task.checkCancellation()
      return try await pool.read { database in
        let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ", ")
        let items = try Self.fetchArchiveItems(
          database,
          sql: """
            \(Self.archiveItemSelectSQL)
            WHERE clipboard_items.id IN (\(placeholders)) AND clipboard_items.deleted_at IS NULL
            """,
          arguments: StatementArguments(ids)
        )
        return try items.compactMap { item -> ArchiveItemSnapshot? in
          try cancellation.check()
          var item = item
          do {
            item.representations = try item.representations.map { try $0.resolvingPayload(with: payloadStore) }
          } catch {
            // A missing external payload must not hide otherwise healthy search results.
            return nil
          }
          return item
        }
      }
    } onCancel: {
      cancellation.cancel()
    }
  }

  private static func search(
    _ request: ArchiveSearchRequest,
    in database: Database,
    checkCancellation: () throws -> Void
  ) throws -> ArchiveSearchPage {
    try checkCancellation()
    let normalizedQuery = request.query.trimmingCharacters(in: .whitespacesAndNewlines)
    let limit = max(request.limit, 0)
    let offset = max(request.offset, 0)
    guard !normalizedQuery.isEmpty, limit > 0 else {
      return ArchiveSearchPage(items: [], nextOffset: nil)
    }

    switch request.mode {
    case .exact:
      return try searchFTS(
        query: normalizedQuery, prefix: false, limit: limit, offset: offset,
        database: database, contentFilter: request.contentFilter
      )
    case .prefix:
      return try searchFTS(
        query: normalizedQuery, prefix: true, limit: limit, offset: offset,
        database: database, contentFilter: request.contentFilter
      )
    case .fuzzy:
      return try searchFuzzy(
        request, limit: limit, offset: offset, database: database, checkCancellation: checkCancellation
      )
    case .regexp:
      return try searchBoundedCandidates(
        request, database: database, checkCancellation: checkCancellation
      ) {
        Self.regularExpressionMatcher(query: $0, item: $1)
      }
    case .mixed:
      let exactPage = try searchFTS(
        query: normalizedQuery, prefix: false, limit: limit, offset: offset,
        database: database, contentFilter: request.contentFilter
      )
      try checkCancellation()
      if !exactPage.items.isEmpty { return exactPage }

      let regexpPage = try searchBoundedCandidates(
        request,
        database: database,
        checkCancellation: checkCancellation
      ) {
        Self.regularExpressionMatcher(query: $0, item: $1)
      }
      if !regexpPage.items.isEmpty { return regexpPage }

      return try searchFuzzy(
        request, limit: limit, offset: offset, database: database, checkCancellation: checkCancellation
      )
    }
  }

  func recentPageQueryPlan(limit: Int = 1) throws -> [String] {
    try pool.read { db in
      let rows = try Row.fetchAll(
        db,
        sql: "EXPLAIN QUERY PLAN \(Self.recentItemsSQL(hasCursor: false))",
        arguments: [max(limit, 1)]
      )
      return rows.map { $0["detail"] }
    }
  }

  func rebuildSearchIndex() throws {
    try pool.write { db in
      try Self.rebuildSearchIndexes(db)
    }
  }

  func searchIndexItemIDs(matching query: String, limit: Int = 50) throws -> [Int64] {
    guard !query.isEmpty, limit > 0 else { return [] }

    return try pool.read { db in
      try Int64.fetchAll(
        db,
        sql: Self.searchIndexItemIDsSQL,
        arguments: [query, limit]
      )
    }
  }

  func searchIndexDefinition() throws -> String? {
    try pool.read { db in
      try Self.searchIndexSQLDefinition(db)
    }
  }

  func representationColumnNames() throws -> [String] {
    try pool.read { db in
      try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('clipboard_representations')")
    }
  }

  func orphanedExternalPayloadFiles() throws -> [ArchivePayloadFile] {
    let referencedPaths = try referencedExternalPayloadRelativePaths()
    return try payloadStore.files().filter { !referencedPaths.contains($0.relativePath) }
  }

  @discardableResult
  func cleanupOrphanedExternalPayloadFiles() throws -> [ArchivePayloadFile] {
    let orphans = try orphanedExternalPayloadFiles()
    for orphan in orphans {
      try payloadStore.delete(relativePath: orphan.relativePath)
    }
    try payloadStore.removeEmptyDirectories()
    return orphans
  }

  func checkpointForPortableExport() throws {
    try pool.writeWithoutTransaction { db in
      try db.execute(sql: "PRAGMA wal_checkpoint(TRUNCATE)")
    }
  }

  func tombstones() throws -> [ArchiveTombstoneSnapshot] {
    try pool.read { db in
      try ArchiveTombstoneSnapshot.fetchAll(
        db,
        sql: "SELECT entity_kind, entity_id, reason, created_at FROM tombstones ORDER BY id"
      )
    }
  }

  @discardableResult
  func deleteItemPermanently(id: Int64) throws -> [ArchivePayloadFile] {
    try pool.write { db in
      try db.execute(sql: "DELETE FROM clipboard_items WHERE id = ?", arguments: [id])
      try db.execute(
        sql: "DELETE FROM tombstones WHERE entity_kind = ? AND entity_id = ?",
        arguments: [Self.clipboardItemTombstoneKind, String(id)]
      )
    }
    return try cleanupOrphanedExternalPayloadFiles()
  }

  func performRetentionMaintenance(
    configuration: ArchiveRetentionConfiguration = .defaults,
    now: Date = Date(),
    batchLimit: Int = Defaults[.archiveMaintenanceBatchLimit]
  ) throws -> ArchiveMaintenanceReport {
    let limit = max(batchLimit, 0)
    guard limit > 0 else { return ArchiveMaintenanceReport() }

    var report = try expireRepresentations(
      configuration: configuration,
      now: now,
      batchLimit: limit
    )
    report.countLimitedItemsSoftDeleted = try softDeleteItemsOverMaximumCount(
      configuration.maximumItemCount,
      now: now,
      batchLimit: limit
    )
    report.tombstonedItemsPhysicallyDeleted = try deleteExpiredTombstonedItems(
      configuration: configuration,
      now: now,
      batchLimit: limit
    )
    report.externalPayloadsDeleted = try cleanupOrphanedExternalPayloadFiles()
    if configuration.vacuumPageCount > 0 {
      try runIncrementalStorageMaintenance(pageCount: configuration.vacuumPageCount)
      report.incrementalVacuumPagesRequested = configuration.vacuumPageCount
    }
    return report
  }

  private func expireRepresentations(
    configuration: ArchiveRetentionConfiguration,
    now: Date,
    batchLimit: Int
  ) throws -> ArchiveMaintenanceReport {
    let candidates = try expiredRepresentationCandidates(
      configuration: configuration,
      now: now,
      batchLimit: batchLimit
    )
    let expiredRepresentationIDs = candidates.map(\.representationID)
    guard !expiredRepresentationIDs.isEmpty else { return ArchiveMaintenanceReport() }

    let affectedItemIDs = Array(Set(candidates.map(\.itemID)))
    let itemIDsWithNoRepresentations = try pool.write { db -> [Int64] in
      try Self.deleteRows(
        from: "clipboard_representations",
        column: "id",
        values: expiredRepresentationIDs,
        db: db
      )
      try Self.refreshSearchDocumentsAfterRepresentationRetention(
        for: affectedItemIDs,
        payloadStore: payloadStore,
        db: db
      )
      try Self.rebuildSearchIndexes(db)
      return try Self.itemIDsWithoutRepresentations(affectedItemIDs, db: db)
    }

    let softDeletedCount = try softDeleteItems(
      itemIDsWithNoRepresentations,
      reason: Self.retentionExpiredTombstoneReason,
      now: now
    )

    return ArchiveMaintenanceReport(
      expiredRepresentationsDeleted: expiredRepresentationIDs.count,
      expiredItemsSoftDeleted: softDeletedCount
    )
  }

  private func expiredRepresentationCandidates(
    configuration: ArchiveRetentionConfiguration,
    now: Date,
    batchLimit: Int
  ) throws -> [RetentionRepresentationRow] {
    var candidates: [RetentionRepresentationRow] = []

    for category in ArchiveRetentionContentCategory.allCases where candidates.count < batchLimit {
      guard let cutoff = configuration.policy(for: category).cutoffDate(now: now) else { continue }
      let remainingLimit = batchLimit - candidates.count
      candidates += try pool.read { db in
        try RetentionRepresentationRow.fetchAll(
          db,
          sql: Self.retentionRepresentationCandidatesSQL(typePredicate: Self.retentionTypePredicate(for: category)),
          arguments: Self.retentionRepresentationCandidateArguments(
            category: category,
            cutoff: Self.archiveTimestamp(cutoff),
            limit: remainingLimit
          )
        )
      }
    }

    return candidates
  }

  private func softDeleteItemsOverMaximumCount(
    _ maximumItemCount: Int?,
    now: Date,
    batchLimit: Int
  ) throws -> Int {
    guard let maximumItemCount, maximumItemCount >= 0 else { return 0 }

    let ids = try pool.read { db in
      try Int64.fetchAll(
        db,
        sql: Self.itemsOverMaximumCountSQL,
        arguments: [maximumItemCount, batchLimit]
      )
    }
    return try softDeleteItems(ids, reason: Self.countLimitTombstoneReason, now: now)
  }

  private func deleteExpiredTombstonedItems(
    configuration: ArchiveRetentionConfiguration,
    now: Date,
    batchLimit: Int
  ) throws -> Int {
    guard let cutoff = configuration.tombstones.cutoffDate(now: now) else { return 0 }
    let cutoffTimestamp = Self.archiveTimestamp(cutoff)

    let ids = try pool.read { db in
      try Int64.fetchAll(
        db,
        sql: Self.expiredTombstonedItemsSQL,
        arguments: [cutoffTimestamp, batchLimit]
      )
    }
    guard !ids.isEmpty else { return 0 }

    try pool.write { db in
      try Self.deleteRows(from: "clipboard_items", column: "id", values: ids, db: db)
      try Self.deleteTombstones(for: ids, db: db)
    }
    return ids.count
  }

  private func softDeleteItems(_ ids: [Int64], reason: String, now: Date) throws -> Int {
    guard !ids.isEmpty else { return 0 }
    let timestamp = Self.archiveTimestamp(now)

    try pool.write { db in
      try Self.softDeleteItems(ids, reason: reason, timestamp: timestamp, db: db)
    }
    return ids.count
  }

  private func runIncrementalStorageMaintenance(pageCount: Int) throws {
    try pool.writeWithoutTransaction { db in
      try db.execute(sql: "PRAGMA wal_checkpoint(PASSIVE)")
      try db.execute(sql: "PRAGMA incremental_vacuum(\(max(pageCount, 0)))")
    }
  }

  private func referencedExternalPayloadRelativePaths() throws -> Set<String> {
    try pool.read { db in
      Set(try String.fetchAll(
        db,
        sql: """
          SELECT DISTINCT relative_path
          FROM clipboard_representations
          WHERE storage_kind = ?
            AND relative_path IS NOT NULL
        """,
        arguments: [ArchivePayloadStorageKind.external.rawValue]
      ))
    }
  }

  private static func searchFTS(
    query: String, prefix: Bool, limit: Int, offset: Int, database: Database, contentFilter: ArchiveContentFilter
  ) throws -> ArchiveSearchPage {
    guard let matchQuery = Self.ftsQuery(for: query, prefix: prefix) else {
      return ArchiveSearchPage(items: [], nextOffset: nil)
    }

    let fetchLimit = limit + 1
    var items = try Self.fetchArchiveItemSummaries(
      database,
      sql: Self.searchItemsSQL(contentFilter: contentFilter),
      arguments: [matchQuery] + contentFilter.sqlArguments + [fetchLimit, offset]
    )
    let hasMore = items.count > limit
    if hasMore {
      items.removeLast()
    }

    return ArchiveSearchPage(
      items: items,
      nextOffset: hasMore ? offset + limit : nil
    )
  }

  private static func searchFuzzy(
    _ request: ArchiveSearchRequest,
    limit: Int,
    offset: Int,
    database: Database,
    checkCancellation: () throws -> Void
  ) throws -> ArchiveSearchPage {
    let candidateLimit = max(request.candidateLimit, 0)
    guard candidateLimit > 0 else {
      return ArchiveSearchPage(items: [], nextOffset: nil)
    }

    let matchQuery = Self.fuzzyFTSQuery(for: request.query)
    var candidates: [ArchiveItemSnapshot] = []
    if let prefixQuery = Self.ftsQuery(for: request.query, prefix: true) {
      candidates = try Self.fetchArchiveItemSummaries(
        database,
        sql: Self.fuzzyPrefixCandidateItemsSQL(contentFilter: request.contentFilter),
        arguments: [prefixQuery] + request.contentFilter.sqlArguments + [candidateLimit, 0]
      )
    }
    if candidates.count < candidateLimit {
      try checkCancellation()
      let indexedIDs = Set(candidates.map(\.id))
      let extra = try fuzzySearchCandidates(
        matching: matchQuery, limit: candidateLimit, database: database, contentFilter: request.contentFilter
      )
      candidates += extra.filter { !indexedIDs.contains($0.id) }.prefix(candidateLimit - candidates.count)
    }
    var rankedMatches = try Self.rankFuzzyMatches(
      query: request.query, candidates: candidates, checkCancellation: checkCancellation
    )
    if rankedMatches.isEmpty, matchQuery != nil {
      try checkCancellation()
      candidates = try fuzzySearchCandidates(
        matching: nil, limit: candidateLimit, database: database, contentFilter: request.contentFilter
      )
      rankedMatches = try Self.rankFuzzyMatches(
        query: request.query, candidates: candidates, checkCancellation: checkCancellation
      )
    }

    let pageItems = rankedMatches.dropFirst(offset).prefix(limit).map(\.item)
    let hasMore = rankedMatches.count > offset + pageItems.count
    return ArchiveSearchPage(
      items: Array(pageItems),
      nextOffset: hasMore ? offset + pageItems.count : nil
    )
  }

  private static func fuzzySearchCandidates(
    matching matchQuery: String?,
    limit: Int,
    database: Database,
    contentFilter: ArchiveContentFilter
  ) throws -> [ArchiveItemSnapshot] {
    if let matchQuery {
      return try Self.fetchArchiveItemSummaries(
        database,
        sql: Self.fuzzySearchCandidateItemsSQL(contentFilter: contentFilter),
        arguments: [matchQuery] + contentFilter.sqlArguments + [limit]
      )
    }
    return try Self.fetchArchiveItemSummaries(
      database,
      sql: Self.searchCandidateItemsSQL(contentFilter: contentFilter),
      arguments: contentFilter.sqlArguments + [limit]
    )
  }

  private static func searchBoundedCandidates(
    _ request: ArchiveSearchRequest,
    database: Database,
    checkCancellation: () throws -> Void,
    matcher: (String, ArchiveItemSnapshot) -> Bool
  ) throws -> ArchiveSearchPage {
    let candidateLimit = max(request.candidateLimit, 0)
    guard candidateLimit > 0 else {
      return ArchiveSearchPage(items: [], nextOffset: nil)
    }

    let candidates = try Self.fetchArchiveItemSummaries(
      database,
      sql: Self.searchCandidateItemsSQL(contentFilter: request.contentFilter),
      arguments: request.contentFilter.sqlArguments + [candidateLimit]
    )
    let matches = try candidates.filter {
      try checkCancellation()
      return matcher(request.query, $0)
    }
    let offset = max(request.offset, 0)
    let limit = max(request.limit, 0)
    let pageItems = Array(matches.dropFirst(offset).prefix(limit))
    let hasMore = matches.count > offset + pageItems.count

    return ArchiveSearchPage(
      items: pageItems,
      nextOffset: hasMore ? offset + pageItems.count : nil
    )
  }

  func softDeleteItem(id: Int64, at deletedAt: Date = Date()) throws {
    try pool.write { db in
      try Self.softDeleteItems(
        [id],
        reason: Self.userDeletedTombstoneReason,
        timestamp: Self.archiveTimestamp(deletedAt),
        db: db
      )
    }
  }

  func softDeleteUnpinnedItems(at deletedAt: Date = Date()) throws {
    try pool.write { db in
      let ids = try Int64.fetchAll(db, sql: Self.unpinnedItemIDsSQL)
      try Self.softDeleteItems(
        ids,
        reason: Self.userDeletedTombstoneReason,
        timestamp: Self.archiveTimestamp(deletedAt),
        db: db
      )
    }
  }

  func softDeleteAllItems(at deletedAt: Date = Date()) throws {
    try pool.write { db in
      let ids = try Int64.fetchAll(db, sql: Self.allVisibleItemIDsSQL)
      try Self.softDeleteItems(
        ids,
        reason: Self.userDeletedTombstoneReason,
        timestamp: Self.archiveTimestamp(deletedAt),
        db: db
      )
    }
  }

  enum PinError: LocalizedError {
    case unavailable, duplicateShortcut, orderChanged

    var errorDescription: String? {
      switch self {
      case .unavailable: String(localized: "This item is no longer available as a pin.")
      case .duplicateShortcut: String(localized: "Another pin already uses this shortcut.")
      case .orderChanged: String(localized: "The pin list changed. Try moving the pin again.")
      }
    }
  }

  func setPin(itemID: Int64, pin: String?, title: String?, at updatedAt: Date = Date()) throws {
    try pool.write { db in
      guard let pin else {
        try db.execute(sql: "DELETE FROM pins WHERE item_id = ?", arguments: [itemID])
        return
      }
      let itemIsVisible = try Bool.fetchOne(
        db, sql: "SELECT deleted_at IS NULL FROM clipboard_items WHERE id = ?", arguments: [itemID]
      )
      guard itemIsVisible == true else { throw PinError.unavailable }
      try Self.validatePinShortcut(pin, itemID: itemID, db: db)
      try db.execute(
        sql: """
          INSERT INTO pins (item_id, position, title, key, updated_at)
          VALUES (?, COALESCE((SELECT MAX(position) + 1 FROM pins), 0), ?, ?, ?)
          ON CONFLICT(item_id) DO UPDATE SET
            title = excluded.title, key = excluded.key, updated_at = excluded.updated_at
        """,
        arguments: [itemID, title, pin, Self.archiveTimestamp(updatedAt)]
      )
    }
  }

  func editPin(itemID: Int64, shortcut: String, alias: String?) throws {
    try pool.write { database in
      try Self.validatePinShortcut(shortcut, itemID: itemID, db: database)
      try database.execute(
        sql: """
          UPDATE pins SET key = ?, title = ?, updated_at = ? WHERE item_id = ?
          AND EXISTS (SELECT 1 FROM clipboard_items WHERE id = pins.item_id AND deleted_at IS NULL)
        """,
        arguments: [shortcut, alias, Self.archiveTimestamp(Date()), itemID]
      )
      guard database.changesCount == 1 else { throw PinError.unavailable }
    }
  }

  func reorderPins(itemIDs: [Int64]) throws {
    try pool.write { database in
      let current = try Int64.fetchAll(database, sql: """
        SELECT pins.item_id FROM pins JOIN clipboard_items ON clipboard_items.id = pins.item_id
        WHERE clipboard_items.deleted_at IS NULL ORDER BY pins.position, pins.item_id DESC
        """)
      guard current.count == itemIDs.count, Set(current) == Set(itemIDs) else { throw PinError.orderChanged }
      guard current != itemIDs else { return }
      let timestamp = Self.archiveTimestamp(Date())
      for (position, id) in itemIDs.enumerated() {
        try database.execute(
          sql: "UPDATE pins SET position = ?, updated_at = ? WHERE item_id = ?",
          arguments: [position, timestamp, id]
        )
      }
    }
  }

  private static func validatePinShortcut(_ shortcut: String, itemID: Int64, db database: Database) throws {
    guard !shortcut.isEmpty else { return }
    let current = try String.fetchOne(database, sql: "SELECT key FROM pins WHERE item_id = ?", arguments: [itemID])
    if current == shortcut { return }
    let duplicate = try Bool.fetchOne(database, sql: """
      SELECT EXISTS (SELECT 1 FROM pins JOIN clipboard_items ON clipboard_items.id = pins.item_id
      WHERE clipboard_items.deleted_at IS NULL AND pins.key = ? COLLATE NOCASE AND pins.item_id != ?)
      """, arguments: [shortcut, itemID]) ?? false
    if duplicate { throw PinError.duplicateShortcut }
  }

  func replaceSearchDocument(itemID: Int64, title: String?, text: String?) throws {
    try pool.write { db in
      try Self.replaceSearchDocument(itemID: itemID, title: title, text: text, db: db)
    }
  }

  func deleteSearchDocument(itemID: Int64) throws {
    try pool.write { db in
      try db.execute(sql: "DELETE FROM clipboard_search_documents WHERE item_id = ?", arguments: [itemID])
    }
  }

  private func fetchRecentPage(
    after cursor: ArchiveRecentPageCursor?, limit: Int, contentFilter: ArchiveContentFilter
  ) throws -> ArchiveRecentPage {
    guard limit > 0 else {
      return ArchiveRecentPage(items: [], nextCursor: nil)
    }

    let fetchLimit = limit + 1
    let arguments: StatementArguments
    if let cursor {
      arguments = [cursor.lastCopiedAt, cursor.lastCopiedAt, cursor.id] + contentFilter.sqlArguments + [fetchLimit]
    } else {
      arguments = contentFilter.sqlArguments + [fetchLimit]
    }

    return try pool.read { db in
      var items = try Self.fetchArchiveItems(
        db,
        sql: Self.recentItemsSQL(hasCursor: cursor != nil, contentFilter: contentFilter),
        arguments: arguments,
        includePayloads: false
      )
      let hasMore = items.count > limit
      if hasMore {
        items.removeLast()
      }
      let nextCursor = hasMore ? items.last.map {
        ArchiveRecentPageCursor(lastCopiedAt: $0.lastSeenAt, id: $0.id)
      } : nil

      return ArchiveRecentPage(items: items, nextCursor: nextCursor)
    }
  }

  private static func fetchArchiveItems(
    _ db: Database,
    sql: String,
    arguments: StatementArguments = [],
    includePayloads: Bool = true,
    payloadStore: ArchivePayloadStore? = nil
  ) throws -> [ArchiveItemSnapshot] {
    var items = try fetchArchiveItemSummaries(db, sql: sql, arguments: arguments)
    try attachRepresentations(
      to: &items,
      includePayloads: includePayloads,
      payloadStore: payloadStore,
      db: db
    )
    return items
  }

  private static func fetchArchiveItemSummaries(
    _ db: Database,
    sql: String,
    arguments: StatementArguments = []
  ) throws -> [ArchiveItemSnapshot] {
    try ArchiveItemSnapshot.fetchAll(db, sql: sql, arguments: arguments)
  }

  private static func attachRepresentations(
    to items: inout [ArchiveItemSnapshot],
    includePayloads: Bool,
    payloadStore: ArchivePayloadStore?,
    db: Database
  ) throws {
    guard !items.isEmpty else { return }

    let itemIDs = items.map(\.id)
    let placeholders = Array(repeating: "?", count: itemIDs.count).joined(separator: ", ")
    let valueSQL = includePayloads ? "value" : "CAST('' AS BLOB) AS value"
    // Classify conventional inline Handoff file URLs without returning their original bytes.
    let jpegFileURLSQL = """
      CASE WHEN type = 'public.file-url' AND storage_kind = 'inline'
        THEN substr(value, -5) = X'2e6a706567' END AS is_jpeg_file_url
      """
    var representations = try ArchiveRepresentationSnapshot.fetchAll(
      db,
      sql: """
        SELECT item_id, type, \(valueSQL), size, payload_hash, storage_kind, relative_path, \(jpegFileURLSQL)
        FROM clipboard_representations
        WHERE item_id IN (\(placeholders))
        ORDER BY item_id, id
        """,
      arguments: StatementArguments(itemIDs)
    )

    if includePayloads, let payloadStore {
      representations = try representations.map { try $0.resolvingPayload(with: payloadStore) }
    }

    let representationsByItemID = Dictionary(grouping: representations, by: \.itemID)

    for index in items.indices {
      items[index].representations = representationsByItemID[items[index].id] ?? []
    }
  }

  private static func ftsQuery(for query: String, prefix: Bool) -> String? {
    let tokens = searchTokens(in: query)
    guard !tokens.isEmpty else { return nil }

    if prefix {
      return tokens.map { "\(quotedFTSToken($0))*" }.joined(separator: " ")
    }

    return tokens.map(quotedFTSToken).joined(separator: " ")
  }

  private static func searchTokens(in query: String) -> [String] {
    var tokens: [String] = []
    var current = ""

    for scalar in query.unicodeScalars {
      if CharacterSet.alphanumerics.contains(scalar) {
        current.unicodeScalars.append(scalar)
      } else if !current.isEmpty {
        tokens.append(current)
        current = ""
      }
    }

    if !current.isEmpty {
      tokens.append(current)
    }

    return tokens
  }

  private static func quotedFTSToken(_ token: String) -> String {
    "\"\(token.replacingOccurrences(of: "\"", with: "\"\""))\""
  }

  private static func regularExpressionMatcher(query: String, item: ArchiveItemSnapshot) -> Bool {
    let searchText = searchableText(for: item)
    guard let expression = try? NSRegularExpression(pattern: query) else {
      return false
    }

    return expression.firstMatch(
      in: searchText,
      options: [],
      range: NSRange(searchText.startIndex..<searchText.endIndex, in: searchText)
    ) != nil
  }

  private static func fuzzyFTSQuery(for query: String) -> String? {
    let grams = searchTokens(in: normalizedFuzzyText(query))
      .flatMap(fuzzySearchGrams)
    guard !grams.isEmpty else { return nil }
    return Array(Set(grams)).sorted().map(quotedFTSToken).joined(separator: " OR ")
  }

  private static func fuzzySearchGrams(for token: String) -> [String] {
    let characters = Array(token)
    guard characters.count >= 3 else { return [] }

    var variants = [characters]
    for index in 0..<(characters.count - 1) {
      var transposed = characters
      transposed.swapAt(index, index + 1)
      variants.append(transposed)
    }

    return variants.flatMap { variant in
      (0...(variant.count - 3)).map { index in
        String(variant[index...(index + 2)])
      }
    }
  }

  private static func rankFuzzyMatches(
    query: String,
    candidates: [ArchiveItemSnapshot],
    checkCancellation: () throws -> Void
  ) throws -> [(item: ArchiveItemSnapshot, score: ArchiveFuzzyRank)] {
    let queryTokens = searchTokens(in: normalizedFuzzyText(query))
    guard !queryTokens.isEmpty else { return [] }
    return try candidates.compactMap { item -> (item: ArchiveItemSnapshot, score: ArchiveFuzzyRank)? in
      try checkCancellation()
      guard let score = try fuzzySearchScore(
        queryTokens: queryTokens, item: item, checkCancellation: checkCancellation
      ) else { return nil }
      return (item, score)
    }.sorted {
      if $0.score != $1.score { return $0.score < $1.score }
      if $0.item.lastSeenAt != $1.item.lastSeenAt { return $0.item.lastSeenAt > $1.item.lastSeenAt }
      return $0.item.id > $1.item.id
    }
  }

  private static func fuzzySearchScore(
    queryTokens: [String], item: ArchiveItemSnapshot, checkCancellation: () throws -> Void
  ) throws -> ArchiveFuzzyRank? {
    // Score fields separately: body matches must not inherit title priority or
    // form a false phrase across the title/body boundary. Exact/prefix candidates
    // provide query-centred body excerpts, including matches deep in long clips.
    let fields = [(item.title, 0), (item.searchTitle, 0), (item.searchText, 1)]
    var seen = Set<String>()
    var tokenFields: [[String]] = []
    var ranks: [ArchiveFuzzyRank] = []
    for (text, priority) in fields {
      guard let text else { continue }
      let bounded = normalizedFuzzyText(String(text.prefix(fuzzySearchLimit)))
      guard seen.insert(bounded).inserted else { continue }
      let tokens = searchTokens(in: bounded)
      tokenFields.append(tokens)
      if let rank = try fuzzyFieldRank(
        queryTokens, tokens: tokens, priority: priority, checkCancellation: checkCancellation
      ) {
        ranks.append(rank)
      }
    }
    if let best = ranks.min(), best.tier <= 1 { return best }
    if queryTokens.count > 1, tokenFields.count > 1 {
      let combined = tokenFields.enumerated().flatMap { index, tokens in
        index == 0 ? tokens : ["\u{0000}"] + tokens
      }
      if let rank = try fuzzyFieldRank(
        queryTokens, tokens: combined, priority: 2, checkCancellation: checkCancellation
      ) {
        ranks.append(rank)
      }
    }
    return ranks.min()
  }

  private static func fuzzyFieldRank(
    _ query: [String], tokens: [String], priority: Int, checkCancellation: () throws -> Void
  ) throws -> ArchiveFuzzyRank? {
    guard !tokens.isEmpty else { return nil }
    let positions = Dictionary(grouping: tokens.indices, by: { tokens[$0] })
    var terms: [(match: ArchiveFuzzyTokenMatch, positions: [Int])] = []
    for queryToken in query {
      try checkCancellation()
      if let exactPositions = positions[queryToken] {
        terms.append((ArchiveFuzzyTokenMatch(tier: 0, typoCost: 0), exactPositions))
        continue
      }
      var best: ArchiveFuzzyTokenMatch?
      var matchedPositions: [Int] = []
      for (candidate, indices) in positions {
        guard let match = fuzzyTokenMatch(query: queryToken, candidate: candidate) else { continue }
        if best.map({ match < $0 }) ?? true {
          best = match
          matchedPositions = indices
        } else if match == best {
          matchedPositions += indices
        }
      }
      guard let best else {
        return initialsRank(query: query, tokens: tokens, priority: priority)
      }
      terms.append((best, matchedPositions.sorted()))
    }
    let gap = orderedFuzzyGap(terms.map(\.positions)) ?? (tokens.count + query.count)
    let tier = terms.map(\.match.tier).max() ?? 0
    let rank = ArchiveFuzzyRank(
      tier: tier == 0 ? (gap == 0 ? 0 : 1) : tier,
      typoCost: terms.map(\.match.typoCost).reduce(0, +) / Double(query.count),
      proximity: gap,
      fieldPriority: priority
    )
    guard rank.tier > 4 else { return rank }
    return min(rank, initialsRank(query: query, tokens: tokens, priority: priority) ?? rank)
  }

  private static func initialsRank(query: [String], tokens: [String], priority: Int) -> ArchiveFuzzyRank? {
    guard query.count == 1, query[0].count >= 2, tokens.count > 1 else { return nil }
    let initials = String(tokens.filter { $0 != "\u{0000}" }.compactMap(\.first))
    guard isSubsequence(query[0], of: initials) else { return nil }
    return ArchiveFuzzyRank(tier: 5, typoCost: 0, proximity: 0, fieldPriority: priority)
  }

  private static func orderedFuzzyGap(_ positions: [[Int]]) -> Int? {
    guard var starts = positions.last else { return nil }
    var ends = starts
    for preceding in positions.dropLast().reversed() {
      var nextStarts: [Int] = []
      var nextEnds: [Int] = []
      var nextIndex = 0
      for position in preceding {
        while nextIndex < starts.count && starts[nextIndex] <= position { nextIndex += 1 }
        guard nextIndex < starts.count else { break }
        nextStarts.append(position)
        nextEnds.append(ends[nextIndex])
      }
      starts = nextStarts
      ends = nextEnds
    }
    return zip(starts, ends).map { $1 - $0 + 1 - positions.count }.min()
  }

  private static func fuzzyTokenMatch(query: String, candidate: String) -> ArchiveFuzzyTokenMatch? {
    if query == candidate { return ArchiveFuzzyTokenMatch(tier: 0, typoCost: 0) }
    if candidate.hasPrefix(query) { return ArchiveFuzzyTokenMatch(tier: 2, typoCost: 0) }
    if candidate.contains(query) { return ArchiveFuzzyTokenMatch(tier: 3, typoCost: 0) }

    let maximumDistance = query.count >= 8 ? 2 : (query.count >= 4 ? 1 : 0)
    if maximumDistance > 0, abs(query.count - candidate.count) <= maximumDistance {
      let distance = damerauLevenshteinDistance(query, candidate, maximumDistance: maximumDistance)
      if distance <= maximumDistance {
        return ArchiveFuzzyTokenMatch(
          tier: 4, typoCost: Double(distance) / Double(max(query.count, candidate.count))
        )
      }
    }
    guard query.count >= 3, isSubsequence(query, of: candidate) else { return nil }
    return ArchiveFuzzyTokenMatch(tier: 6, typoCost: 0)
  }

  private static func damerauLevenshteinDistance(
    _ lhs: String, _ rhs: String, maximumDistance: Int
  ) -> Int {
    let lhs = Array(lhs)
    let rhs = Array(rhs)
    guard !lhs.isEmpty else { return rhs.count }
    guard !rhs.isEmpty else { return lhs.count }
    let unmatched = maximumDistance + 1
    var previousPrevious = Array(repeating: unmatched, count: rhs.count + 1)
    var previous = Array(0...rhs.count)

    // Only distances within the accepted band affect ranking. Keep three rows
    // for adjacent transpositions instead of allocating the full matrix.
    for row in 1...lhs.count {
      var current = Array(repeating: unmatched, count: rhs.count + 1)
      current[0] = row
      let lower = max(1, row - maximumDistance)
      let upper = min(rhs.count, row + maximumDistance)
      guard lower <= upper else { return unmatched }
      for column in lower...upper {
        current[column] = min(
          previous[column] + 1,
          current[column - 1] + 1,
          previous[column - 1] + (lhs[row - 1] == rhs[column - 1] ? 0 : 1)
        )
        if row > 1, column > 1,
           lhs[row - 1] == rhs[column - 2], lhs[row - 2] == rhs[column - 1] {
          current[column] = min(current[column], previousPrevious[column - 2] + 1)
        }
      }
      if (current.min() ?? unmatched) > maximumDistance { return unmatched }
      previousPrevious = previous
      previous = current
    }
    return previous[rhs.count]
  }

  private static func isSubsequence(_ query: String, of candidate: String) -> Bool {
    var queryIndex = query.startIndex
    for character in candidate where queryIndex < query.endIndex {
      if character == query[queryIndex] {
        query.formIndex(after: &queryIndex)
      }
    }
    return queryIndex == query.endIndex
  }

  private static func normalizedFuzzyText(_ value: String) -> String {
    value.folding(
      options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
      locale: Locale(identifier: "en_US_POSIX")
    )
  }

  private static func searchableText(for item: ArchiveItemSnapshot) -> String {
    [item.title, item.searchTitle, item.searchText]
      .compactMap { $0 }
      .joined(separator: " ")
  }

  private static let fuzzySearchLimit = 5_000

  private static func makeConfiguration() -> Configuration {
    var configuration = Configuration()
    configuration.foreignKeysEnabled = true
    configuration.busyMode = .timeout(1)
    configuration.prepareDatabase { db in
      try db.execute(sql: "PRAGMA foreign_keys = ON")
      try db.execute(sql: "PRAGMA synchronous = NORMAL")
      try db.execute(sql: "PRAGMA busy_timeout = 1000")
    }
    return configuration
  }

  private static func makeMigrator() -> DatabaseMigrator {
    var migrator = DatabaseMigrator()
    migrator.registerMigration("v1_archive_schema", foreignKeyChecks: .immediate) { db in
      try createInitialSchema(db)
    }
    migrator.registerMigration("v2_import_metadata", foreignKeyChecks: .immediate) { db in
      if try !clipboardRepresentationsHavePayloadHash(db) {
        try db.execute(sql: "ALTER TABLE clipboard_representations ADD COLUMN payload_hash TEXT")
      }
      if try !pinsHaveKey(db) {
        try db.execute(sql: "ALTER TABLE pins ADD COLUMN key TEXT")
      }
    }
    migrator.registerMigration("v3_recent_page_indexes", foreignKeyChecks: .immediate) { db in
      try db.execute(sql: Self.recentItemsIndexSQL)
    }
    migrator.registerMigration("v4_external_content_search_index", foreignKeyChecks: .immediate) { db in
      try migrateSearchDocumentsToExternalContent(db)
    }
    migrator.registerMigration("v5_hybrid_payload_metadata", foreignKeyChecks: .immediate) { db in
      if try !clipboardRepresentationsHaveStorageKind(db) {
        try db.execute(sql: "ALTER TABLE clipboard_representations ADD COLUMN storage_kind TEXT NOT NULL DEFAULT 'inline'")
      }
      if try !clipboardRepresentationsHaveRelativePath(db) {
        try db.execute(sql: "ALTER TABLE clipboard_representations ADD COLUMN relative_path TEXT")
      }
    }
    migrator.registerMigration("v6_live_write_hash_index", foreignKeyChecks: .immediate) { db in
      try db.execute(sql: Self.liveWriteHashIndexSQL)
    }
    migrator.registerMigration("v7_trigram_fuzzy_search_index", foreignKeyChecks: .immediate) { database in
      try database.execute(sql: fuzzySearchIndexSQL)
      try dropSearchDocumentTriggers(database)
      try createSearchDocumentTriggers(database)
      try rebuildFuzzySearchIndex(database)
    }
    migrator.registerMigration("v8_text_cache_changes", foreignKeyChecks: .immediate) { db in
      try TextSearchCache.installChangeJournal(in: db)
    }
    return migrator
  }

  private final class TextSearchCache: @unchecked Sendable {
    private static let journalCapacity = 4_096
    private let queue = DispatchQueue(label: "org.p0deje.Maccy.archive-text-cache", qos: .userInitiated)
    private let lock = NSLock()
    // Admission state is lock-protected; only queue accesses the index itself.
    private var readyScope: ArchiveTextCacheScope?
    private var pendingWarms = 0
    private var index: Index?

    private final class Index {
      let scope: ArchiveTextCacheScope
      let database: DatabaseQueue
      var generation: Int64?
      var ageCutoff: String?

      init(scope: ArchiveTextCacheScope) throws {
        self.scope = scope
        database = try DatabaseQueue()
        try database.write { db in
          try db.execute(sql: """
            CREATE VIRTUAL TABLE text_cache_fts USING fts5(title, body, prefix='2 3 4');
            CREATE TABLE text_cache_recency (id INTEGER PRIMARY KEY, last_seen_at TEXT NOT NULL);
            CREATE INDEX text_cache_last_seen_at ON text_cache_recency(last_seen_at);
            """)
        }
      }
    }

    func warm(scope: ArchiveTextCacheScope, archive: DatabasePool) async throws -> ArchiveTextCacheUsage {
      try await run(scope: scope, archive: archive, coldResult: nil) { memory, _ in
        let count = try Int.fetchOne(memory, sql: "SELECT count(*) FROM text_cache_recency") ?? 0
        let pageCount = try Int64.fetchOne(memory, sql: "PRAGMA page_count") ?? 0
        let pageSize = try Int64.fetchOne(memory, sql: "PRAGMA page_size") ?? 0
        return ArchiveTextCacheUsage(itemCount: count, estimatedBytes: pageCount * pageSize)
      }
    }

    func run<Value: Sendable>(
      scope: ArchiveTextCacheScope,
      archive: DatabasePool,
      coldResult: Value?,
      operation: @escaping @Sendable (Database, Database) throws -> Value
    ) async throws -> Value {
      let cancellation = ArchiveSearchCancellation()
      return try await withTaskCancellationHandler {
        try Task.checkCancellation()
        let value: Value = try await withCheckedThrowingContinuation { continuation in
          lock.lock()
          defer { lock.unlock() }
          if let coldResult {
            guard readyScope == scope, pendingWarms == 0 else {
              continuation.resume(returning: coldResult)
              return
            }
          } else {
            pendingWarms += 1
          }

          queue.async { [self] in
            let result = Result {
              try cancellation.check()
              if index?.scope != scope {
                index = nil
              }
              let current = try index ?? Index(scope: scope)
              let value = try archive.read { disk in
                let generation = try Int64.fetchOne(
                  disk, sql: "SELECT COALESCE(MAX(generation), 0) FROM archive_text_cache_changes"
                ) ?? 0
                let cutoff = Self.ageCutoff(for: scope)
                if current.generation != generation || current.ageCutoff != cutoff {
                  try current.database.write { memory in
                    try Self.synchronize(
                      current, generation: generation, cutoff: cutoff,
                      disk: disk, memory: memory, cancellation: cancellation
                    )
                    try cancellation.check()
                  }
                  current.generation = generation
                  current.ageCutoff = cutoff
                }
                try cancellation.check()
                let value = try current.database.read { memory in try operation(memory, disk) }
                try cancellation.check()
                return value
              }
              index = current
              return value
            }
            // Cancellation rolls back an unfinished index write. Keep the last consistent generation.
            if case .failure(let error) = result, !(error is CancellationError) { index = nil }
            lock.lock()
            readyScope = index?.scope
            if coldResult == nil { pendingWarms -= 1 }
            lock.unlock()
            continuation.resume(with: result)
          }
        }
        try Task.checkCancellation()
        return value
      } onCancel: {
        cancellation.cancel()
      }
    }

    private static func ageCutoff(for scope: ArchiveTextCacheScope) -> String? {
      guard case .recentAge(let age) = scope else { return nil }
      let seconds = age.isFinite ? max(age, 0) : 0
      return ArchiveDatabase.archiveTimestamp(Date().addingTimeInterval(-seconds))
    }

    private static func synchronize(
      _ index: Index, generation: Int64, cutoff: String?,
      disk: Database, memory: Database, cancellation: ArchiveSearchCancellation
    ) throws {
      let scope = index.scope
      guard let previous = index.generation, generation >= previous,
            generation - previous <= Int64(journalCapacity),
            cutoff.map({ $0 >= (index.ageCutoff ?? $0) }) ?? true else {
        // A journal gap or backwards clock requires a fresh scope snapshot.
        try memory.execute(sql: "DELETE FROM text_cache_fts; DELETE FROM text_cache_recency")
        var sql = documentSQL
        var arguments: StatementArguments = []
        if let cutoff {
          sql += " AND clipboard_items.last_seen_at >= ?"
          arguments += [cutoff]
        }
        if case .recentCount(let count) = scope {
          sql += " ORDER BY clipboard_items.last_seen_at DESC, clipboard_items.id DESC LIMIT ?"
          arguments += [max(count, 0)]
        }
        let rows = try Row.fetchCursor(disk, sql: sql, arguments: arguments)
        while let row = try rows.next() {
          try cancellation.check()
          try insertDocument(row, in: memory)
        }
        return
      }

      if let cutoff, cutoff != index.ageCutoff {
        try memory.execute(sql: """
          DELETE FROM text_cache_fts WHERE rowid IN (SELECT id FROM text_cache_recency WHERE last_seen_at < ?);
          DELETE FROM text_cache_recency WHERE last_seen_at < ?;
          """, arguments: [cutoff, cutoff])
      }
      guard generation != previous else { return }

      var changed = Set(try Int64.fetchAll(disk, sql: """
        SELECT DISTINCT item_id FROM archive_text_cache_changes WHERE generation > ?
        """, arguments: [previous]))
      if case .recentCount(let count) = scope {
        let selected = Set(try Int64.fetchAll(disk, sql: """
          SELECT id FROM clipboard_items WHERE deleted_at IS NULL
          ORDER BY last_seen_at DESC, id DESC LIMIT ?
          """, arguments: [max(count, 0)]))
        let indexed = Set(try Int64.fetchAll(memory, sql: "SELECT id FROM text_cache_recency"))
        for id in indexed.subtracting(selected) {
          try cancellation.check()
          try deleteDocument(id, from: memory)
        }
        // Untouched items can enter after a newer item leaves the count window.
        changed.formIntersection(selected)
        changed.formUnion(selected.subtracting(indexed))
      }

      var sql = documentSQL + " AND clipboard_items.id = ?"
      if cutoff != nil { sql += " AND clipboard_items.last_seen_at >= ?" }
      let statement = try disk.cachedStatement(sql: sql)
      for id in changed {
        try cancellation.check()
        try deleteDocument(id, from: memory)
        var arguments: StatementArguments = [id]
        if let cutoff { arguments += [cutoff] }
        if let row = try Row.fetchOne(statement, arguments: arguments) {
          try insertDocument(row, in: memory)
        }
      }
    }

    private static let documentSQL = """
      SELECT clipboard_items.id, clipboard_items.last_seen_at,
        pins.title AS pin_title, clipboard_search_documents.title AS document_title,
        clipboard_search_documents.text AS body
      FROM clipboard_items
      LEFT JOIN pins ON pins.item_id = clipboard_items.id
      LEFT JOIN clipboard_search_documents ON clipboard_search_documents.item_id = clipboard_items.id
      WHERE clipboard_items.deleted_at IS NULL
      """

    private static func insertDocument(_ row: Row, in db: Database) throws {
      let id: Int64 = row["id"]
      let lastSeenAt: String = row["last_seen_at"]
      let body: String? = row["body"]
      var seen: Set<String> = []
      // Search documents are retention-filtered; the display title can outlive a redacted document.
      let titles: [String?] = [row["pin_title"], row["document_title"]]
      let title = titles.compactMap { $0 }.filter { seen.insert($0).inserted }.joined(separator: " ")
      try db.execute(sql: "INSERT INTO text_cache_fts(rowid, title, body) VALUES (?, ?, ?)",
                     arguments: [id, title, body])
      try db.execute(sql: "INSERT INTO text_cache_recency(id, last_seen_at) VALUES (?, ?)",
                     arguments: [id, lastSeenAt])
    }

    private static func deleteDocument(_ id: Int64, from db: Database) throws {
      try db.execute(sql: "DELETE FROM text_cache_fts WHERE rowid = ?", arguments: [id])
      try db.execute(sql: "DELETE FROM text_cache_recency WHERE id = ?", arguments: [id])
    }

    static func matchingIDs(_ match: String, limit: Int, in db: Database) throws -> [Int64] {
      let sql = """
        SELECT rowid FROM text_cache_fts WHERE text_cache_fts MATCH ?
        ORDER BY bm25(text_cache_fts, 10.0, 1.0), rowid DESC LIMIT ?
        """
      let titleIDs = try Int64.fetchAll(db, sql: sql, arguments: ["title : (\(match))", limit])
      guard titleIDs.count < limit else { return titleIDs }
      let titleSet = Set(titleIDs)
      let widerIDs = try Int64.fetchAll(db, sql: sql, arguments: [match, limit])
      return titleIDs + widerIDs.lazy.filter { !titleSet.contains($0) }.prefix(limit - titleIDs.count)
    }

    static func installChangeJournal(in db: Database) throws {
      // Fixed-size ring. WAL readers see both revisions and document changes atomically,
      // including writes made by bootstrap/maintenance through another connection.
      try db.execute(sql: """
        CREATE TABLE archive_text_cache_changes (
          slot INTEGER PRIMARY KEY,
          generation INTEGER NOT NULL UNIQUE,
          item_id INTEGER NOT NULL
        )
        """)
      for (table, id, updates) in [
        ("clipboard_items", "id", "last_seen_at, deleted_at"),
        ("clipboard_search_documents", "item_id", "title, text"),
        ("pins", "item_id", "title"),
      ] {
        for (event, reference) in [("INSERT", "new"), ("UPDATE OF \(updates)", "new"), ("DELETE", "old")] {
          let name = event.split(separator: " ")[0].lowercased()
          try db.execute(sql: """
            CREATE TRIGGER archive_text_cache_\(table)_\(name) AFTER \(event) ON \(table) BEGIN
              INSERT INTO archive_text_cache_changes (slot, generation, item_id)
              VALUES (
                ((SELECT COALESCE(MAX(generation), 0) FROM archive_text_cache_changes) + 1) % \(journalCapacity),
                (SELECT COALESCE(MAX(generation), 0) FROM archive_text_cache_changes) + 1,
                \(reference).\(id)
              )
              ON CONFLICT(slot) DO UPDATE SET generation = excluded.generation, item_id = excluded.item_id;
            END
            """)
        }
      }
    }
  }

  private static func createInitialSchema(_ db: Database) throws {
    for statement in initialSchemaStatements {
      try db.execute(sql: statement)
    }
  }

  private static func migrateSearchDocumentsToExternalContent(_ db: Database) throws {
    let usesExternalContent = try searchIndexUsesExternalContent(db)
    let legacyRows = usesExternalContent ? [] : try legacySearchDocumentRows(db)

    try db.execute(sql: searchDocumentsTableSQL)
    for row in legacyRows {
      try replaceSearchDocument(
        itemID: row.itemID,
        title: row.title,
        text: row.text,
        db: db
      )
    }

    try dropSearchDocumentTriggers(db)
    if !usesExternalContent, try searchIndexExists(db) {
      try db.execute(sql: "DROP TABLE clipboard_search_docs")
    }
    try db.execute(sql: searchIndexSQL)
    try createSearchDocumentTriggers(db)
    try rebuildTextSearchIndex(db)
  }

  private static func insertLegacyItem(
    _ item: HistoryItem,
    itemIndex: Int,
    pinPosition: inout Int,
    report: inout ArchiveImportReport,
    payloadStore: ArchivePayloadStore,
    inlinePayloadThresholdBytes: Int,
    db: Database
  ) throws {
    guard shouldImportLegacyItem(item) else { return }

    let archiveContents = archiveableContents(from: item.contents)
    guard !archiveContents.isEmpty else { return }

    let sourceAppID = try upsertSourceApp(item.application, db: db)
    let itemID = try insertClipboardItem(
      item,
      itemHash: itemHash(for: hashRepresentations(archiveContents.map(\.content))),
      sourceAppID: sourceAppID,
      db: db
    )

    for archivedContent in archiveContents {
      guard let value = archivedContent.content.value else {
        report.errors.append(ArchiveImportError(
          itemIndex: itemIndex,
          contentIndex: archivedContent.originalIndex,
          reason: "HistoryItemContent value is nil"
        ))
        continue
      }

      do {
        try insertRepresentation(
          archivedContent.content,
          value: value,
          itemID: itemID,
          payloadStore: payloadStore,
          inlinePayloadThresholdBytes: inlinePayloadThresholdBytes,
          db: db
        )
        report.representationsImported += 1
      } catch {
        report.errors.append(ArchiveImportError(
          itemIndex: itemIndex,
          contentIndex: archivedContent.originalIndex,
          reason: error.localizedDescription
        ))
      }
    }

    try insertSearchDocument(title: item.title, contents: archiveContents.map { $0.content }, itemID: itemID, db: db)
    report.searchDocumentsImported += 1

    if let pin = item.pin, !pin.isEmpty {
      try insertPin(pin, item: item, itemID: itemID, position: pinPosition, db: db)
      pinPosition += 1
      report.pinsImported += 1
    }

    report.itemsImported += 1
  }

  private static func shouldImportLegacyItem(_ item: HistoryItem) -> Bool {
    if shouldIgnoreSourceApp(item.application) {
      return false
    }

    let pasteboardTypes = Set(item.contents.map { NSPasteboard.PasteboardType($0.type) })
    return !shouldIgnorePasteboardTypes(pasteboardTypes) && !shouldIgnoreRegexp(in: item.contents)
  }

  private static func shouldIgnorePasteboardTypes(_ types: Set<NSPasteboard.PasteboardType>) -> Bool {
    let ignoredTypes = NSPasteboard.PasteboardType.privacyMarkerTypes
      .union(Defaults[.ignoredPasteboardTypes].map { NSPasteboard.PasteboardType($0) })

    return types.isDisjoint(with: Defaults[.enabledPasteboardTypes]) ||
      !types.isDisjoint(with: ignoredTypes)
  }

  private static func shouldIgnoreSourceApp(_ bundleIdentifier: String?) -> Bool {
    guard let bundleIdentifier else { return false }

    if Defaults[.ignoreAllAppsExceptListed] {
      return !Defaults[.ignoredApps].contains(bundleIdentifier)
    } else {
      return Defaults[.ignoredApps].contains(bundleIdentifier)
    }
  }

  private static func shouldIgnoreRegexp(in contents: [HistoryItemContent]) -> Bool {
    contents.contains { content in
      guard NSPasteboard.PasteboardType(content.type) == .string,
            let value = content.value,
            let string = String(data: value, encoding: .utf8) else {
        return false
      }
      return IgnoredRegexps.shared.matches(string)
    }
  }

  private static func archiveableContents(
    from contents: [HistoryItemContent]
  ) -> [(originalIndex: Int, content: HistoryItemContent)] {
    let enabledTypes = Defaults[.enabledPasteboardTypes]
    return contents.enumerated().compactMap { index, content in
      let type = NSPasteboard.PasteboardType(content.type)
      guard type != .source, enabledTypes.contains(type),
            !content.type.starts(with: dynamicTypePrefix),
            !content.type.starts(with: microsoftSourcePrefix) else {
        return nil
      }

      return (originalIndex: index, content: content)
    }
  }

  private static func upsertSourceApp(_ bundleIdentifier: String?, db: Database) throws -> Int64? {
    guard let bundleIdentifier, !bundleIdentifier.isEmpty else {
      return nil
    }

    let sourceAppName = sourceAppName(for: bundleIdentifier)
    try db.execute(
      sql: """
        INSERT INTO source_apps (bundle_identifier, name, updated_at)
        VALUES (?, ?, ?)
        ON CONFLICT(bundle_identifier) DO UPDATE SET
          name = excluded.name,
          updated_at = excluded.updated_at
      """,
      arguments: [bundleIdentifier, sourceAppName, archiveTimestamp(Date())]
    )

    return try Int64.fetchOne(
      db,
      sql: "SELECT id FROM source_apps WHERE bundle_identifier = ?",
      arguments: [bundleIdentifier]
    )
  }

  private static func insertClipboardItem(
    _ item: HistoryItem,
    itemHash: String,
    sourceAppID: Int64?,
    db: Database
  ) throws -> Int64 {
    try db.execute(
      sql: """
        INSERT INTO clipboard_items (
          source_app_id,
          item_hash,
          title,
          first_seen_at,
          last_seen_at,
          change_count
        )
        VALUES (?, ?, ?, ?, ?, ?)
      """,
      arguments: [
        sourceAppID,
        itemHash,
        item.title,
        archiveTimestamp(item.firstCopiedAt),
        archiveTimestamp(item.lastCopiedAt),
        item.numberOfCopies,
      ]
    )

    return db.lastInsertedRowID
  }

  private static func visibleItemID(id: Int64, db: Database) throws -> Int64? {
    try Int64.fetchOne(
      db,
      sql: "SELECT id FROM clipboard_items WHERE id = ? AND deleted_at IS NULL",
      arguments: [id]
    )
  }

  private static func visibleItemID(itemHash: String, db: Database) throws -> Int64? {
    try Int64.fetchOne(
      db,
      sql: """
        SELECT id
        FROM clipboard_items
        WHERE item_hash = ?
          AND deleted_at IS NULL
        ORDER BY last_seen_at DESC, id DESC
        LIMIT 1
      """,
      arguments: [itemHash]
    )
  }

  private static func updateClipboardItem(
    id: Int64,
    item: HistoryItem,
    itemHash: String,
    sourceAppID: Int64?,
    db: Database
  ) throws {
    try db.execute(
      sql: """
        UPDATE clipboard_items
        SET source_app_id = COALESCE(source_app_id, ?),
            item_hash = ?,
            title = COALESCE(NULLIF(title, ''), ?),
            last_seen_at = ?,
            change_count = change_count + ?,
            deleted_at = NULL
        WHERE id = ?
      """,
      arguments: [
        sourceAppID,
        itemHash,
        item.title,
        archiveTimestamp(item.lastCopiedAt),
        max(item.numberOfCopies, 1),
        id,
      ]
    )
  }

  private static func representationsMatch(
    _ metadata: [ArchiveRepresentationSnapshot],
    captured: [HashedRepresentation],
    db: Database
  ) throws -> Bool {
    guard let itemID = metadata.first?.itemID else { return false }

    // Item hashes are order-insensitive. Match ordered storage descriptors, then check inline bytes in SQLite.
    let rows = try Row.fetchAll(db, sql: """
      SELECT id, item_id, type, CAST('' AS BLOB) AS value, size, payload_hash, storage_kind, relative_path
      FROM clipboard_representations
      WHERE item_id = ?
      ORDER BY id
      """, arguments: [itemID])
    guard rows.count == metadata.count else { return false }

    for index in rows.indices {
      let expected = metadata[index]
      let stored = try ArchiveRepresentationSnapshot(row: rows[index])
      guard stored == expected, stored.type.utf8.elementsEqual(expected.type.utf8) else { return false }
      if expected.storageKind == .inline {
        let representationID: Int64 = rows[index]["id"]
        guard try Int.fetchOne(
          db,
          sql: "SELECT 1 FROM clipboard_representations WHERE id = ? AND value = ?",
          arguments: [representationID, captured[index].value]
        ) != nil else { return false }
      }
    }
    return true
  }

  private static func insertRepresentation(
    _ content: HistoryItemContent,
    value: Data,
    itemID: Int64,
    payloadStore: ArchivePayloadStore,
    inlinePayloadThresholdBytes: Int,
    db: Database
  ) throws {
    let representation = HashedRepresentation(type: content.type, value: value, hash: payloadHash(for: value))
    let metadata = try prepareRepresentation(
      representation,
      itemID: itemID,
      payloadStore: payloadStore,
      inlinePayloadThresholdBytes: inlinePayloadThresholdBytes
    )
    try insertRepresentation(metadata, value: value, db: db)
  }

  private static func prepareRepresentation(
    _ representation: HashedRepresentation,
    itemID: Int64,
    payloadStore: ArchivePayloadStore,
    inlinePayloadThresholdBytes: Int
  ) throws -> ArchiveRepresentationSnapshot {
    let value = representation.value
    let isInline = value.count <= max(inlinePayloadThresholdBytes, 0)
    // External payload writes are content-addressed; ensure the file exists even when reusing the DB row.
    let relativePath = isInline ? nil : try payloadStore.write(value, hash: representation.hash).relativePath
    return ArchiveRepresentationSnapshot(
      itemID: itemID,
      type: representation.type,
      value: Data(),
      size: value.count,
      payloadHash: representation.hash,
      storageKind: isInline ? .inline : .external,
      relativePath: relativePath
    )
  }

  private static func insertRepresentation(
    _ representation: ArchiveRepresentationSnapshot,
    value: Data,
    db: Database
  ) throws {
    try db.execute(
      sql: """
        INSERT INTO clipboard_representations (
          item_id,
          type,
          value,
          size,
          payload_hash,
          storage_kind,
          relative_path
        )
        VALUES (?, ?, ?, ?, ?, ?, ?)
      """,
      arguments: [
        representation.itemID,
        representation.type,
        representation.storageKind == .inline ? value : Data(),
        representation.size,
        representation.payloadHash,
        representation.storageKind.rawValue,
        representation.relativePath,
      ]
    )
  }

  private static func insertSearchDocument(
    title: String,
    contents: [HistoryItemContent],
    itemID: Int64,
    db: Database
  ) throws {
    try replaceSearchDocument(itemID: itemID, title: title, text: previewableText(contents, title: title), db: db)
  }

  private static func previewableText(_ contents: [HistoryItemContent], title: String) -> String {
    let fileURLText = contents
      .filter { NSPasteboard.PasteboardType($0.type) == .fileURL }
      .compactMap { content -> String? in
        guard let value = content.value else { return nil }
        return URL(dataRepresentation: value, relativeTo: nil, isAbsolute: true)?.absoluteString.removingPercentEncoding
      }
      .joined(separator: "\n")

    if !fileURLText.isEmpty {
      return fileURLText
    }

    if let text = stringValue(for: .string, in: contents), !text.isEmpty {
      return text
    }

    if let rtf = attributedStringValue(for: .rtf, in: contents), !rtf.string.isEmpty {
      return rtf.string
    }

    if let html = attributedStringValue(for: .html, in: contents), !html.string.isEmpty {
      return html.string
    }

    return title
  }

  private static func stringValue(for type: NSPasteboard.PasteboardType, in contents: [HistoryItemContent]) -> String? {
    guard let value = contents.first(where: { NSPasteboard.PasteboardType($0.type) == type })?.value else {
      return nil
    }

    return String(data: value, encoding: .utf8)
  }

  private static func attributedStringValue(
    for type: NSPasteboard.PasteboardType,
    in contents: [HistoryItemContent]
  ) -> NSAttributedString? {
    guard let value = contents.first(where: { NSPasteboard.PasteboardType($0.type) == type })?.value else {
      return nil
    }

    switch type {
    case .rtf:
      return NSAttributedString(rtf: value, documentAttributes: nil)
    case .html:
      return NSAttributedString(html: value, documentAttributes: nil)
    default:
      return nil
    }
  }

  private static func replaceSearchDocument(itemID: Int64, title: String?, text: String?, db: Database) throws {
    try db.execute(
      sql: """
        INSERT INTO clipboard_search_documents (item_id, title, text)
        VALUES (?, ?, ?)
        ON CONFLICT(item_id) DO UPDATE SET
          title = excluded.title,
          text = excluded.text
      """,
      arguments: [itemID, title, text]
    )
  }

  private static func refreshSearchDocumentsAfterRepresentationRetention(
    for itemIDs: [Int64],
    payloadStore: ArchivePayloadStore,
    db: Database
  ) throws {
    guard !itemIDs.isEmpty else { return }

    try deleteSearchDocuments(for: itemIDs, db: db)
    for row in try retainedSearchDocumentRows(for: itemIDs, payloadStore: payloadStore, db: db) {
      try replaceSearchDocument(itemID: row.itemID, title: row.title, text: row.text, db: db)
    }
  }

  private static func deleteSearchDocuments(for itemIDs: [Int64], db: Database) throws {
    guard !itemIDs.isEmpty else { return }
    try db.execute(
      sql: """
        DELETE FROM clipboard_search_documents
        WHERE item_id IN (\(placeholders(count: itemIDs.count)))
        """,
      arguments: StatementArguments(itemIDs)
    )
  }

  private static func retainedSearchDocumentRows(
    for itemIDs: [Int64],
    payloadStore: ArchivePayloadStore,
    db: Database
  ) throws -> [SearchDocumentRow] {
    let itemRows = try Row.fetchAll(
      db,
      sql: """
        SELECT id, title
        FROM clipboard_items
        WHERE id IN (\(placeholders(count: itemIDs.count)))
          AND deleted_at IS NULL
        ORDER BY id
        """,
      arguments: StatementArguments(itemIDs)
    )
    guard !itemRows.isEmpty else { return [] }

    let representations = try ArchiveRepresentationSnapshot.fetchAll(
      db,
      sql: """
        SELECT item_id, type, value, size, payload_hash, storage_kind, relative_path
        FROM clipboard_representations
        WHERE item_id IN (\(placeholders(count: itemIDs.count)))
        ORDER BY item_id, id
        """,
      arguments: StatementArguments(itemIDs)
    )
    let representationsByItemID = Dictionary(grouping: representations, by: \.itemID)

    return try itemRows.compactMap { itemRow in
      let itemID: Int64 = itemRow["id"]
      guard let searchText = try retainedSearchText(
        for: representationsByItemID[itemID] ?? [],
        payloadStore: payloadStore
      ) else {
        return nil
      }

      return SearchDocumentRow(itemID: itemID, title: itemRow["title"], text: searchText)
    }
  }

  private static func retainedSearchText(
    for representations: [ArchiveRepresentationSnapshot],
    payloadStore: ArchivePayloadStore
  ) throws -> String? {
    let text = try representations.compactMap {
      try searchText(for: $0, payloadStore: payloadStore)
    }.joined(separator: "\n")

    return nonEmptySearchText(text)
  }

  private static func searchText(
    for representation: ArchiveRepresentationSnapshot,
    payloadStore: ArchivePayloadStore
  ) throws -> String? {
    let value = try representation.resolvingPayload(with: payloadStore).value

    switch NSPasteboard.PasteboardType(representation.type) {
    case .string:
      return nonEmptySearchText(String(data: value, encoding: .utf8))
    case .html:
      return attributedStringText(from: value, documentType: .html)
    case .rtf:
      return attributedStringText(from: value, documentType: .rtf)
    case .fileURL:
      return nonEmptySearchText(URL(dataRepresentation: value, relativeTo: nil)?.path)
    default:
      return nil
    }
  }

  private static func attributedStringText(
    from data: Data,
    documentType: NSAttributedString.DocumentType
  ) -> String? {
    if let attributedString = try? NSAttributedString(
      data: data,
      options: [.documentType: documentType],
      documentAttributes: nil
    ) {
      return nonEmptySearchText(attributedString.string)
    }

    return nonEmptySearchText(String(data: data, encoding: .utf8))
  }

  private static func nonEmptySearchText(_ text: String?) -> String? {
    let trimmedText = text?.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmedText?.isEmpty == false ? trimmedText : nil
  }

  private static func insertPin(
    _ pin: String,
    item: HistoryItem,
    itemID: Int64,
    position: Int,
    db: Database
  ) throws {
    try db.execute(
      sql: """
        INSERT INTO pins (item_id, position, title, key)
        VALUES (?, ?, ?, ?)
      """,
      arguments: [itemID, position, item.title, pin]
    )
  }

  private static func softDeleteItems(
    _ ids: [Int64],
    reason: String,
    timestamp: String,
    db: Database
  ) throws {
    guard !ids.isEmpty else { return }
    try updateRows(
      table: "clipboard_items",
      assignment: "deleted_at = ?",
      column: "id",
      values: ids,
      leadingArguments: [timestamp],
      extraPredicate: "deleted_at IS NULL",
      db: db
    )
    for id in ids {
      try upsertTombstone(
        entityKind: clipboardItemTombstoneKind,
        entityID: String(id),
        reason: reason,
        timestamp: timestamp,
        db: db
      )
    }
  }

  private static func itemIDsWithoutRepresentations(_ ids: [Int64], db: Database) throws -> [Int64] {
    guard !ids.isEmpty else { return [] }
    return try Int64.fetchAll(
      db,
      sql: """
        SELECT clipboard_items.id
        FROM clipboard_items
        WHERE clipboard_items.id IN (\(placeholders(count: ids.count)))
          AND clipboard_items.deleted_at IS NULL
          AND NOT EXISTS (
            SELECT 1
            FROM clipboard_representations
            WHERE clipboard_representations.item_id = clipboard_items.id
          )
        """,
      arguments: StatementArguments(ids)
    )
  }

  private static func deleteRows(
    from table: String,
    column: String,
    values: [Int64],
    db: Database
  ) throws {
    guard !values.isEmpty else { return }
    try db.execute(
      sql: "DELETE FROM \(table) WHERE \(column) IN (\(placeholders(count: values.count)))",
      arguments: StatementArguments(values)
    )
  }

  private static func updateRows(
    table: String,
    assignment: String,
    column: String,
    values: [Int64],
    leadingArguments: StatementArguments = [],
    extraPredicate: String? = nil,
    db: Database
  ) throws {
    guard !values.isEmpty else { return }
    let extraPredicateSQL = extraPredicate.map { " AND \($0)" } ?? ""
    var arguments = leadingArguments
    arguments += StatementArguments(values)
    try db.execute(
      sql: """
        UPDATE \(table)
        SET \(assignment)
        WHERE \(column) IN (\(placeholders(count: values.count)))\(extraPredicateSQL)
        """,
      arguments: arguments
    )
  }

  private static func deleteTombstones(for ids: [Int64], db: Database) throws {
    guard !ids.isEmpty else { return }
    var arguments: StatementArguments = [clipboardItemTombstoneKind]
    arguments += StatementArguments(ids.map(String.init))
    try db.execute(
      sql: """
        DELETE FROM tombstones
        WHERE entity_kind = ?
          AND entity_id IN (\(placeholders(count: ids.count)))
        """,
      arguments: arguments
    )
  }

  private static func upsertTombstone(
    entityKind: String,
    entityID: String,
    reason: String,
    timestamp: String,
    db: Database
  ) throws {
    try db.execute(
      sql: """
        INSERT INTO tombstones (entity_kind, entity_id, reason, created_at)
        VALUES (?, ?, ?, ?)
        ON CONFLICT(entity_kind, entity_id) DO UPDATE SET
          reason = excluded.reason,
          created_at = excluded.created_at
        """,
      arguments: [entityKind, entityID, reason, timestamp]
    )
  }

  private static func placeholders(count: Int) -> String {
    Array(repeating: "?", count: count).joined(separator: ", ")
  }

  private static func checkFTS5Availability(_ db: Database) -> Bool {
    do {
      try db.execute(sql: "CREATE VIRTUAL TABLE temp.__maccy_fts5_smoke USING fts5(content)")
      try db.execute(sql: "DROP TABLE temp.__maccy_fts5_smoke")
      return true
    } catch {
      return false
    }
  }

  private static func searchIndexExists(_ db: Database) throws -> Bool {
    try (Int.fetchOne(
      db,
      sql: "SELECT COUNT(*) FROM sqlite_master WHERE name = 'clipboard_search_docs'"
    ) ?? 0) > 0
  }

  private static func searchIndexUsesExternalContent(_ db: Database) throws -> Bool {
    guard let definition = try searchIndexSQLDefinition(db)?.lowercased() else {
      return false
    }

    return definition.contains("content='clipboard_search_documents'") ||
      definition.contains("content=\"clipboard_search_documents\"") ||
      definition.contains("content=clipboard_search_documents")
  }

  private static func searchIndexSQLDefinition(_ db: Database) throws -> String? {
    try String.fetchOne(
      db,
      sql: "SELECT sql FROM sqlite_master WHERE name = 'clipboard_search_docs'"
    )
  }

  private static func legacySearchDocumentRows(_ db: Database) throws -> [SearchDocumentRow] {
    guard try searchIndexExists(db) else { return [] }

    return try SearchDocumentRow.fetchAll(
      db,
      sql: "SELECT item_id, title, text FROM clipboard_search_docs WHERE item_id IS NOT NULL"
    )
  }

  private static func dropSearchDocumentTriggers(_ db: Database) throws {
    for trigger in searchDocumentTriggerNames {
      try db.execute(sql: "DROP TRIGGER IF EXISTS \(trigger)")
    }
  }

  private static func createSearchDocumentTriggers(_ db: Database) throws {
    for statement in searchDocumentTriggerStatements {
      try db.execute(sql: statement)
    }
  }

  private static func rebuildSearchIndexes(_ database: Database) throws {
    try rebuildTextSearchIndex(database)
    try rebuildFuzzySearchIndex(database)
  }

  private static func rebuildTextSearchIndex(_ db: Database) throws {
    try db.execute(sql: "INSERT INTO clipboard_search_docs(clipboard_search_docs) VALUES('rebuild')")
  }

  private static func rebuildFuzzySearchIndex(_ database: Database) throws {
    try database.execute(sql: "INSERT INTO clipboard_search_trigrams(clipboard_search_trigrams) VALUES('rebuild')")
  }

  private static func clipboardRepresentationsHavePayloadHash(_ db: Database) throws -> Bool {
    try clipboardRepresentationsHaveColumn("payload_hash", db)
  }

  private static func clipboardRepresentationsHaveStorageKind(_ db: Database) throws -> Bool {
    try clipboardRepresentationsHaveColumn("storage_kind", db)
  }

  private static func clipboardRepresentationsHaveRelativePath(_ db: Database) throws -> Bool {
    try clipboardRepresentationsHaveColumn("relative_path", db)
  }

  private static func clipboardRepresentationsHaveColumn(_ name: String, _ db: Database) throws -> Bool {
    try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('clipboard_representations')")
      .contains(name)
  }

  private static func pinsHaveKey(_ db: Database) throws -> Bool {
    try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('pins')")
      .contains("key")
  }

  private static func sourceAppName(for bundleIdentifier: String) -> String {
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
      let bundle = Bundle(url: url)
      return bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String ??
        url.deletingPathExtension().lastPathComponent
    }

    if bundleIdentifier.hasSuffix(".app") {
      return URL(fileURLWithPath: bundleIdentifier).deletingPathExtension().lastPathComponent
    }

    return bundleIdentifier
  }

  private struct HashedRepresentation {
    let type: String
    let value: Data
    let hash: String
  }

  private static func hashRepresentations(_ contents: [HistoryItemContent]) -> [HashedRepresentation] {
    contents.map { content in
      let value = content.value ?? Data()
      return HashedRepresentation(type: content.type, value: value, hash: payloadHash(for: value))
    }
  }

  private static func itemHash(for representations: [HashedRepresentation]) -> String {
    let sorted = representations.sorted { lhs, rhs in
      if lhs.type == rhs.type {
        return lhs.hash < rhs.hash
      }
      return lhs.type < rhs.type
    }

    var hasher = SHA256()
    for representation in sorted {
      hashLengthPrefixed(Data(representation.type.utf8), into: &hasher)
      hashLengthPrefixed(representation.value, into: &hasher)
    }

    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }

  private static func payloadHash(for data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  private static func hashLengthPrefixed(_ value: Data, into hasher: inout SHA256) {
    var length = UInt64(value.count).bigEndian
    withUnsafeBytes(of: &length) { hasher.update(bufferPointer: $0) }
    hasher.update(data: value)
  }

  private static func archiveTimestamp(_ date: Date) -> String {
    archiveDateFormatter.string(from: date)
  }
}

enum ArchiveDatabaseBootstrap {
  private static let retentionMaintenanceScheduler = ArchiveMaintenanceScheduler()
  private static let retentionMaintenanceInterval: TimeInterval = 60 * 60
  private static var database: ArchiveDatabase?

  static func bootstrapIfEnabled() {
    guard ArchiveDatabaseFeature.isEnabled else {
      return
    }

    do {
      let database = try sharedDatabase()
      Task.detached(priority: .background) {
        runRetentionMaintenance(database)
      }
      retentionMaintenanceScheduler.start(interval: retentionMaintenanceInterval) {
        runRetentionMaintenance(database)
      }
    } catch {
      NSLog("Maccy archive database bootstrap failed: \(error.localizedDescription)")
    }
  }

  static func popupHistoryStoreIfEnabled() -> (any PopupHistoryStore)? {
    guard ArchiveDatabaseFeature.isEnabled else {
      return nil
    }

    do {
      return ArchivePopupHistoryStore(database: try sharedDatabase())
    } catch {
      NSLog("Maccy archive popup history store failed: \(error.localizedDescription)")
      return nil
    }
  }

  static func archiveBrowsingStoreIfEnabled() -> (any ArchiveBrowsingStore)? {
    guard ArchiveDatabaseFeature.isEnabled else {
      return nil
    }

    do {
      return ArchivePopupHistoryStore(database: try sharedDatabase())
    } catch {
      NSLog("Maccy archive mode store failed: \(error.localizedDescription)")
      return nil
    }
  }

  private static func runRetentionMaintenance(_ database: ArchiveDatabase) {
    do {
      _ = try retentionMaintenanceScheduler.runOnceIfIdle {
        _ = try database.performRetentionMaintenance()
      }
    } catch {
      NSLog("Maccy archive retention maintenance failed: \(error.localizedDescription)")
    }
  }

  private static func sharedDatabase() throws -> ArchiveDatabase {
    if let database {
      return database
    }

    let database = try ArchiveDatabase.open()
    _ = try database.healthCheck()
    Self.database = database
    return database
  }
}

private let archiveDateFormatter: ISO8601DateFormatter = {
  let formatter = ISO8601DateFormatter()
  formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  formatter.timeZone = TimeZone(secondsFromGMT: 0)
  return formatter
}()

private extension ArchiveDatabase {
  static let clipboardItemTombstoneKind = "clipboard_item"
  static let userDeletedTombstoneReason = "user_deleted"
  static let retentionExpiredTombstoneReason = "retention_expired"
  static let countLimitTombstoneReason = "retention_count_limit"
  static let dynamicTypePrefix = "dyn."
  static let microsoftSourcePrefix = "com.microsoft.ole.source."

  static func retentionRepresentationCandidatesSQL(typePredicate: String) -> String {
    """
    SELECT
      clipboard_representations.id AS representation_id,
      clipboard_representations.item_id,
      clipboard_representations.type,
      clipboard_items.last_seen_at
    FROM clipboard_representations
    JOIN clipboard_items ON clipboard_items.id = clipboard_representations.item_id
    WHERE clipboard_items.deleted_at IS NULL
      AND clipboard_items.last_seen_at < ?
      AND \(typePredicate)
      AND NOT EXISTS (
        SELECT 1
        FROM pins
        WHERE pins.item_id = clipboard_items.id
      )
    ORDER BY clipboard_items.last_seen_at ASC, clipboard_representations.id ASC
    LIMIT ?
    """
  }

  static func retentionTypePredicate(for category: ArchiveRetentionContentCategory) -> String {
    switch category {
    case .plainText:
      return "clipboard_representations.type = ?"
    case .richTextAndWebContent, .images:
      return "clipboard_representations.type IN (\(placeholders(count: retentionPasteboardTypes(for: category).count)))"
    case .files:
      return "clipboard_representations.type = ?"
    case .otherUnknownBinary:
      return "clipboard_representations.type NOT IN (\(placeholders(count: knownRetentionPasteboardTypes.count)))"
    }
  }

  static func retentionRepresentationCandidateArguments(
    category: ArchiveRetentionContentCategory,
    cutoff: String,
    limit: Int
  ) -> StatementArguments {
    var arguments: StatementArguments = [cutoff]
    arguments += StatementArguments(retentionPasteboardTypes(for: category))
    arguments += StatementArguments([limit])
    return arguments
  }

  static func retentionPasteboardTypes(for category: ArchiveRetentionContentCategory) -> [String] {
    switch category {
    case .plainText:
      return [NSPasteboard.PasteboardType.string.rawValue]
    case .richTextAndWebContent:
      return [NSPasteboard.PasteboardType.rtf.rawValue, NSPasteboard.PasteboardType.html.rawValue]
    case .images:
      return [
        NSPasteboard.PasteboardType.png.rawValue,
        NSPasteboard.PasteboardType.tiff.rawValue,
        NSPasteboard.PasteboardType.jpeg.rawValue,
        NSPasteboard.PasteboardType.heic.rawValue,
      ]
    case .files:
      return [NSPasteboard.PasteboardType.fileURL.rawValue]
    case .otherUnknownBinary:
      return knownRetentionPasteboardTypes
    }
  }

  static let knownRetentionPasteboardTypes = [
    NSPasteboard.PasteboardType.string.rawValue,
    NSPasteboard.PasteboardType.rtf.rawValue,
    NSPasteboard.PasteboardType.html.rawValue,
    NSPasteboard.PasteboardType.png.rawValue,
    NSPasteboard.PasteboardType.tiff.rawValue,
    NSPasteboard.PasteboardType.jpeg.rawValue,
    NSPasteboard.PasteboardType.heic.rawValue,
    NSPasteboard.PasteboardType.fileURL.rawValue,
  ]

  static let itemsOverMaximumCountSQL = """
    SELECT id
    FROM (
      SELECT clipboard_items.id,
             row_number() OVER (ORDER BY clipboard_items.last_seen_at DESC, clipboard_items.id DESC) AS row_number
      FROM clipboard_items
      WHERE clipboard_items.deleted_at IS NULL
        AND NOT EXISTS (
          SELECT 1
          FROM pins
          WHERE pins.item_id = clipboard_items.id
        )
    )
    WHERE row_number > ?
    ORDER BY row_number ASC
    LIMIT ?
    """

  static let expiredTombstonedItemsSQL = """
    SELECT id
    FROM clipboard_items
    WHERE deleted_at IS NOT NULL
      AND deleted_at < ?
    ORDER BY deleted_at ASC, id ASC
    LIMIT ?
    """

  static let unpinnedItemIDsSQL = """
    SELECT id
    FROM clipboard_items
    WHERE deleted_at IS NULL
      AND NOT EXISTS (
        SELECT 1
        FROM pins
        WHERE pins.item_id = clipboard_items.id
      )
    """

  static let allVisibleItemIDsSQL = """
    SELECT id
    FROM clipboard_items
    WHERE deleted_at IS NULL
    """

  static let schemaTablesSQL = """
    SELECT name
    FROM sqlite_master
    WHERE type = 'table'
      AND name NOT LIKE 'sqlite_%'
    ORDER BY name
    """

  static let schemaTableCountSQL = """
    SELECT COUNT(*)
    FROM sqlite_master
    WHERE type = 'table'
      AND name NOT LIKE 'sqlite_%'
    """

  static let archiveItemSelectSQL = """
    SELECT
      clipboard_items.id,
      source_apps.bundle_identifier AS source_app_bundle_identifier,
      source_apps.name AS source_app_name,
      clipboard_items.item_hash,
      clipboard_items.title,
      clipboard_items.first_seen_at,
      clipboard_items.last_seen_at,
      clipboard_items.change_count,
      clipboard_items.deleted_at,
      pins.position AS pin_position,
      pins.key AS pin_key,
      pins.title AS pin_title,
      clipboard_search_documents.title AS search_title,
      clipboard_search_documents.text AS search_text
    FROM clipboard_items
    LEFT JOIN source_apps ON source_apps.id = clipboard_items.source_app_id
    LEFT JOIN pins ON pins.item_id = clipboard_items.id
    LEFT JOIN clipboard_search_documents ON clipboard_search_documents.item_id = clipboard_items.id
    """

  static let archiveItemsSQL = """
    \(archiveItemSelectSQL)
    ORDER BY clipboard_items.id
    """

  static let archiveItemByIDSQL = """
    \(archiveItemSelectSQL)
    WHERE clipboard_items.id = ?
    """

  static let popupArchiveItemSelectSQL = """
    SELECT
      clipboard_items.id,
      source_apps.bundle_identifier AS source_app_bundle_identifier,
      source_apps.name AS source_app_name,
      clipboard_items.item_hash,
      clipboard_items.title,
      clipboard_items.first_seen_at,
      clipboard_items.last_seen_at,
      clipboard_items.change_count,
      clipboard_items.deleted_at,
      pins.position AS pin_position,
      pins.key AS pin_key,
      pins.title AS pin_title,
      NULL AS search_title,
      NULL AS search_text
    FROM clipboard_items
    LEFT JOIN source_apps ON source_apps.id = clipboard_items.source_app_id
    LEFT JOIN pins ON pins.item_id = clipboard_items.id
    """

  static func pinnedItemsSQL(contentFilter: ArchiveContentFilter) -> String {
    """
      \(popupArchiveItemSelectSQL)
      WHERE clipboard_items.deleted_at IS NULL
        AND pins.item_id IS NOT NULL
      \(contentFilter.sqlPredicate)
      ORDER BY pins.position, clipboard_items.id DESC
      """
  }

  static let assignedPinsSQL = """
    SELECT DISTINCT lower(pins.key)
    FROM pins
    JOIN clipboard_items ON clipboard_items.id = pins.item_id
    WHERE clipboard_items.deleted_at IS NULL
      AND pins.key IS NOT NULL AND pins.key != ''
    """

  static let recentItemsIndexSQL = """
    CREATE INDEX IF NOT EXISTS clipboard_items_recent_not_deleted_index
    ON clipboard_items(last_seen_at DESC, id DESC)
    WHERE deleted_at IS NULL
    """

  static let liveWriteHashIndexSQL = """
    CREATE INDEX IF NOT EXISTS clipboard_items_visible_hash_index
    ON clipboard_items(item_hash, last_seen_at DESC, id DESC)
    WHERE deleted_at IS NULL
    """

  static func recentItemsSQL(hasCursor: Bool, contentFilter: ArchiveContentFilter = .all) -> String {
    let cursorPredicate = hasCursor ? """

      AND (
        clipboard_items.last_seen_at < ?
        OR (clipboard_items.last_seen_at = ? AND clipboard_items.id < ?)
      )
    """ : ""

    return """
      \(popupArchiveItemSelectSQL)
      WHERE clipboard_items.deleted_at IS NULL
        AND NOT EXISTS (
          SELECT 1
          FROM pins
          WHERE pins.item_id = clipboard_items.id
        )\(cursorPredicate)
      \(contentFilter.sqlPredicate)
      ORDER BY clipboard_items.last_seen_at DESC, clipboard_items.id DESC
      LIMIT ?
      """
  }

  static let archiveRepresentationsSQL = """
    SELECT item_id, type, value, size, payload_hash, storage_kind, relative_path
    FROM clipboard_representations
    ORDER BY item_id, id
    """

  static let searchIndexItemIDsSQL = """
    SELECT clipboard_search_docs.rowid
    FROM clipboard_search_docs
    JOIN clipboard_items ON clipboard_items.id = clipboard_search_docs.rowid
    WHERE clipboard_search_docs MATCH ?
      AND clipboard_items.deleted_at IS NULL
    ORDER BY clipboard_search_docs.rowid
    LIMIT ?
    """

  static func searchItemsSQL(contentFilter: ArchiveContentFilter) -> String {
    """
      \(archiveItemSelectSQL)
      JOIN clipboard_search_docs ON clipboard_search_docs.rowid = clipboard_items.id
      WHERE clipboard_search_docs MATCH ?
        AND clipboard_items.deleted_at IS NULL
      \(contentFilter.sqlPredicate)
      ORDER BY bm25(clipboard_search_docs), clipboard_items.last_seen_at DESC, clipboard_items.id DESC
      LIMIT ? OFFSET ?
      """
  }

  // Read bounded, query-centred excerpts for scoring, not the beginning of a
  // multi-megabyte clipboard entry. Selection still loads the original payload.
  static func fuzzyPrefixCandidateItemsSQL(contentFilter: ArchiveContentFilter) -> String {
    searchItemsSQL(contentFilter: contentFilter)
      .replacingOccurrences(
        of: "clipboard_search_documents.text AS search_text",
        with: "snippet(clipboard_search_docs, 1, '', '', ' … ', 64) AS search_text"
      )
      .replacingOccurrences(of: "bm25(clipboard_search_docs)", with: "bm25(clipboard_search_docs, 5.0, 1.0)")
  }

  static func fuzzySearchCandidateItemsSQL(contentFilter: ArchiveContentFilter) -> String {
    """
      \(archiveItemSelectSQL)
      JOIN clipboard_search_trigrams ON clipboard_search_trigrams.rowid = clipboard_items.id
      WHERE clipboard_search_trigrams MATCH ?
        AND clipboard_items.deleted_at IS NULL
      \(contentFilter.sqlPredicate)
      ORDER BY bm25(clipboard_search_trigrams, 5.0, 1.0), clipboard_items.last_seen_at DESC, clipboard_items.id DESC
      LIMIT ?
      """
  }

  static func searchCandidateItemsSQL(contentFilter: ArchiveContentFilter) -> String {
    """
      \(archiveItemSelectSQL)
      WHERE clipboard_items.deleted_at IS NULL
      \(contentFilter.sqlPredicate)
      ORDER BY clipboard_items.last_seen_at DESC, clipboard_items.id DESC
      LIMIT ?
      """
  }

  static let searchDocumentsTableSQL = """
    CREATE TABLE IF NOT EXISTS clipboard_search_documents (
      item_id INTEGER PRIMARY KEY REFERENCES clipboard_items(id) ON DELETE CASCADE,
      title TEXT,
      text TEXT
    )
    """

  static let searchIndexSQL = """
    CREATE VIRTUAL TABLE IF NOT EXISTS clipboard_search_docs USING fts5(
      title,
      text,
      content='clipboard_search_documents',
      content_rowid='item_id',
      tokenize='unicode61 remove_diacritics 1',
      prefix='2 3 4'
    )
    """

  static let fuzzySearchIndexSQL = """
    CREATE VIRTUAL TABLE IF NOT EXISTS clipboard_search_trigrams USING fts5(
      title,
      text,
      content='clipboard_search_documents',
      content_rowid='item_id',
      tokenize='trigram remove_diacritics 1'
    )
    """

  static let searchDocumentAfterInsertTriggerName = "clipboard_search_documents_ai"
  static let searchDocumentAfterDeleteTriggerName = "clipboard_search_documents_ad"
  static let searchDocumentAfterUpdateTriggerName = "clipboard_search_documents_au"

  static let searchDocumentTriggerNames = [
    searchDocumentAfterInsertTriggerName,
    searchDocumentAfterDeleteTriggerName,
    searchDocumentAfterUpdateTriggerName,
  ]

  static let searchDocumentAfterInsertTriggerSQL = """
    CREATE TRIGGER IF NOT EXISTS clipboard_search_documents_ai
    AFTER INSERT ON clipboard_search_documents BEGIN
      INSERT INTO clipboard_search_docs(rowid, title, text)
      VALUES (new.item_id, new.title, new.text);
      INSERT INTO clipboard_search_trigrams(rowid, title, text)
      VALUES (new.item_id, new.title, new.text);
    END
    """

  static let searchDocumentAfterDeleteTriggerSQL = """
    CREATE TRIGGER IF NOT EXISTS clipboard_search_documents_ad
    AFTER DELETE ON clipboard_search_documents BEGIN
      INSERT INTO clipboard_search_docs(clipboard_search_docs, rowid, title, text)
      VALUES ('delete', old.item_id, old.title, old.text);
      INSERT INTO clipboard_search_trigrams(clipboard_search_trigrams, rowid, title, text)
      VALUES ('delete', old.item_id, old.title, old.text);
    END
    """

  static let searchDocumentAfterUpdateTriggerSQL = """
    CREATE TRIGGER IF NOT EXISTS clipboard_search_documents_au
    AFTER UPDATE ON clipboard_search_documents BEGIN
      INSERT INTO clipboard_search_docs(clipboard_search_docs, rowid, title, text)
      VALUES ('delete', old.item_id, old.title, old.text);
      INSERT INTO clipboard_search_trigrams(clipboard_search_trigrams, rowid, title, text)
      VALUES ('delete', old.item_id, old.title, old.text);
      INSERT INTO clipboard_search_docs(rowid, title, text)
      VALUES (new.item_id, new.title, new.text);
      INSERT INTO clipboard_search_trigrams(rowid, title, text)
      VALUES (new.item_id, new.title, new.text);
    END
    """

  static let searchDocumentTriggerStatements = [
    searchDocumentAfterInsertTriggerSQL,
    searchDocumentAfterDeleteTriggerSQL,
    searchDocumentAfterUpdateTriggerSQL,
  ]

  static let initialSchemaStatements = [
    """
    CREATE TABLE source_apps (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      bundle_identifier TEXT UNIQUE,
      name TEXT,
      created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
      updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    )
    """,
    """
    CREATE TABLE clipboard_items (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      uuid TEXT NOT NULL UNIQUE DEFAULT (lower(hex(randomblob(16)))),
      source_app_id INTEGER,
      item_hash TEXT,
      title TEXT,
      first_seen_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
      last_seen_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
      change_count INTEGER NOT NULL DEFAULT 1,
      deleted_at TEXT,
      FOREIGN KEY (source_app_id) REFERENCES source_apps(id) ON DELETE SET NULL
    )
    """,
    "CREATE INDEX clipboard_items_source_app_id_index ON clipboard_items(source_app_id)",
    "CREATE INDEX clipboard_items_last_seen_at_index ON clipboard_items(last_seen_at)",
    recentItemsIndexSQL,
    liveWriteHashIndexSQL,
    """
    CREATE TABLE clipboard_representations (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      item_id INTEGER NOT NULL REFERENCES clipboard_items(id) ON DELETE CASCADE,
      type TEXT NOT NULL,
      value BLOB NOT NULL,
      size INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
      UNIQUE (item_id, type)
    )
    """,
    "CREATE INDEX clipboard_representations_item_id_index ON clipboard_representations(item_id)",
    searchDocumentsTableSQL,
    searchIndexSQL,
    fuzzySearchIndexSQL,
    searchDocumentAfterInsertTriggerSQL,
    searchDocumentAfterDeleteTriggerSQL,
    searchDocumentAfterUpdateTriggerSQL,
    """
    CREATE TABLE pins (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      item_id INTEGER NOT NULL UNIQUE REFERENCES clipboard_items(id) ON DELETE CASCADE,
      position INTEGER NOT NULL,
      title TEXT,
      created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
      updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    )
    """,
    "CREATE INDEX pins_position_index ON pins(position)",
    """
    CREATE TABLE tombstones (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      entity_kind TEXT NOT NULL,
      entity_id TEXT NOT NULL,
      reason TEXT,
      created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
      UNIQUE (entity_kind, entity_id)
    )
    """,
  ]
}
