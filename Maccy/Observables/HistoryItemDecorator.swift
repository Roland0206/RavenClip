import AppKit.NSWorkspace
import Defaults
import Foundation
import Observation
import Sauce

private let exactMatchOptions: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

private func exactMatchRanges(in text: String, query: String) -> [Range<String.Index>] {
  let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
  guard !query.isEmpty else { return [] }

  var ranges: [Range<String.Index>] = []
  var searchStart = text.startIndex
  while !Task.isCancelled, searchStart < text.endIndex,
        let range = text.range(of: query, options: exactMatchOptions, range: searchStart..<text.endIndex) {
    ranges.append(range)
    searchStart = range.upperBound
  }
  return ranges
}

struct PreviewSearchContent: Equatable {
  static let maximumLength = 10_000

  let text: String
  let matchRanges: [NSRange]

  var firstMatchRange: NSRange? { matchRanges.first }

  init(text: String, query: String) {
    let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty, let firstMatch = text.range(of: query, options: exactMatchOptions) else {
      self.text = String(text.prefix(Self.maximumLength))
      matchRanges = []
      return
    }

    let visibleText = Self.window(in: text, around: firstMatch)
    self.text = visibleText
    matchRanges = exactMatchRanges(in: visibleText, query: query).map { NSRange($0, in: visibleText) }
  }

  private static func window(in text: String, around match: Range<String.Index>) -> String {
    let matchLength = text.distance(from: match.lowerBound, to: match.upperBound)
    let windowLength = max(maximumLength, matchLength)
    let leadingContext = (windowLength - matchLength) / 2
    var start = text.index(match.lowerBound, offsetBy: -leadingContext, limitedBy: text.startIndex) ?? text.startIndex
    let end = text.index(start, offsetBy: windowLength, limitedBy: text.endIndex) ?? text.endIndex
    if end == text.endIndex {
      start = text.index(end, offsetBy: -windowLength, limitedBy: text.startIndex) ?? text.startIndex
    }
    return String(text[start..<end])
  }

}

typealias AccessoryImageGenerator = (String) -> NSImage?
typealias ImageDimensionsExtractor = @Sendable (Data) -> ImageDimensions?

@Observable
class HistoryItemDecorator: Identifiable, Hashable, HasVisibility {
  static func == (lhs: HistoryItemDecorator, rhs: HistoryItemDecorator) -> Bool {
    return lhs.id == rhs.id
  }

  static var previewImageSize: NSSize { NSScreen.forPopup?.visibleFrame.size ?? NSSize(width: 2048, height: 1536) }
  static var thumbnailImageSize: NSSize { NSSize(width: 340, height: Defaults[.imageMaxHeight]) }

  let id: String
  let contentRevision = UUID()

  var title: String = ""
  var displayTitle: String { title.safeLayoutTitle }
  var accessibilityTitle: String {
    if !displayTitle.isEmpty { return String(displayTitle.prefix(160)) }
    return hasImage ? String(localized: "Image") : String(localized: "Untitled clipboard item")
  }
  var attributedTitle: AttributedString?

  var isVisible: Bool = true
  var selectionIndex: Int = -1
  var isSelected: Bool {
    return selectionIndex != -1
  }
  var shortcuts: [KeyShortcut] = []
  private let knownImage: Bool
  private var resolvedHandoffImage = false
  var hasImage: Bool { knownImage || resolvedHandoffImage }
  var isImagePreviewCandidate: Bool { hasImage || popupRow?.mayHaveHandoffImage == true }

  @ObservationIgnored private lazy var cachedApplication = resolveApplicationName()
  var application: String? { cachedApplication }
  @ObservationIgnored private lazy var cachedApplicationImage = ApplicationImageCache.shared.getImage(
    bundleIdentifier: applicationBundleIdentifier, universalClipboard: isUniversalClipboard
  )
  var applicationImage: ApplicationImage { cachedApplicationImage }

  var previewText: String { String((item?.previewableText ?? title).prefix(PreviewSearchContent.maximumLength)) }

  func previewSearchContent(query: String) -> PreviewSearchContent {
    PreviewSearchContent(text: item?.previewableText ?? title, query: query)
  }

  @MainActor
  func loadPreviewSearchContent(query: String) async -> PreviewSearchContent? {
    let source = await loadPreviewItem()
    guard !Task.isCancelled else { return nil }
    let text = source?.previewableText ?? title
    let task = Task.detached(priority: .userInitiated) { () -> PreviewSearchContent? in
      guard !Task.isCancelled else { return nil }
      return PreviewSearchContent(text: text, query: query)
    }
    return await withTaskCancellationHandler {
      let content = await task.value
      return Task.isCancelled ? nil : content
    } onCancel: {
      task.cancel()
    }
  }

  @ObservationIgnored private let accessoryImageGenerator: AccessoryImageGenerator
  @ObservationIgnored private var cachedAccessoryImage: NSImage?
  @ObservationIgnored private var cachedAccessoryImageTitle: String?
  func accessoryImage(showColorSwatches: Bool) -> NSImage? {
    guard showColorSwatches else { return nil }
    guard cachedAccessoryImageTitle != title else {
      return cachedAccessoryImage
    }

    cachedAccessoryImage = accessoryImageGenerator(title)
    cachedAccessoryImageTitle = title
    return cachedAccessoryImage
  }

  @ObservationIgnored private let imageDimensionsExtractor: ImageDimensionsExtractor
  private(set) var previewImageDimensions: ImageDimensions?
  private var resolvedImageByteCount: Int?
  @ObservationIgnored private var didLoadImageDimensions = false
  var thumbnailImage: NSImage?
  var previewImage: NSImage?

  var firstCopiedAt: Date { item?.firstCopiedAt ?? popupRow?.firstCopiedAt ?? .distantPast }
  var lastCopiedAt: Date { item?.lastCopiedAt ?? popupRow?.lastCopiedAt ?? .distantPast }
  var numberOfCopies: Int { item?.numberOfCopies ?? popupRow?.numberOfCopies ?? 0 }
  var pin: String? { item?.pin ?? popupRow?.pin }
  var isPinned: Bool { pin != nil }
  var isUnpinned: Bool { pin == nil }
  private var applicationBundleIdentifier: String? { item?.application ?? popupRow?.applicationBundleIdentifier }
  private var isUniversalClipboard: Bool { item?.universalClipboard ?? popupRow?.isUniversalClipboard ?? false }

  var imageSize: String? {
    let size = popupRow?.imageContent?.size ?? resolvedImageByteCount ?? item?.imageData?.count
    return size.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
  }

  func hash(into hasher: inout Hasher) { hasher.combine(id) }

  let item: HistoryItem?
  private(set) var popupRow: PopupHistoryRow?
  @ObservationIgnored private let materialize: (@MainActor () throws -> HistoryItem)?
  @ObservationIgnored private let materializeForPreview: (@MainActor () async throws -> HistoryItem)?
  @ObservationIgnored private let loadArchiveImageData: (@MainActor () async throws -> Data?)?

  init(
    _ item: HistoryItem,
    shortcuts: [KeyShortcut] = [],
    accessoryImageGenerator: @escaping AccessoryImageGenerator = { ColorImage.from($0) },
    imageDimensionsExtractor: @escaping ImageDimensionsExtractor = { ImageDimensions(data: $0) }
  ) {
    self.item = item
    id = "legacy-\(ObjectIdentifier(item))"
    self.shortcuts = shortcuts
    title = item.title
    knownImage = item.hasImageRepresentation
    self.accessoryImageGenerator = accessoryImageGenerator
    self.imageDimensionsExtractor = imageDimensionsExtractor
    materialize = nil
    materializeForPreview = nil
    loadArchiveImageData = nil

    synchronizeItemPin()
    synchronizeItemTitle()
  }

  init(
    row: PopupHistoryRow,
    materialize: @escaping @MainActor () throws -> HistoryItem,
    materializeForPreview: @escaping @MainActor () async throws -> HistoryItem,
    loadArchiveImageData: @escaping @MainActor () async throws -> Data?
  ) {
    item = nil
    id = row.id
    popupRow = row
    title = row.title
    knownImage = row.imageContent != nil || row.handoffFileURL?.isJPEGFileURL == true
    if let pin = row.pin { shortcuts = KeyShortcut.create(character: pin) }
    accessoryImageGenerator = { ColorImage.from($0) }
    imageDimensionsExtractor = { ImageDimensions(data: $0) }
    self.materialize = materialize
    self.materializeForPreview = materializeForPreview
    self.loadArchiveImageData = loadArchiveImageData
  }

  @MainActor
  func materializeForAction() throws -> HistoryItem {
    if let item { return item }
    guard let materialize else { throw PopupHistoryStoreError.unsupportedRow(id) }
    return try materialize()
  }

  var unaliasedTitle: String { popupRow?.originalTitle ?? title }

  func updatePin(_ pin: String?) {
    item?.pin = pin
    popupRow?.pin = pin
    if pin == nil, var row = popupRow {
      row.pinTitle = nil
      row.pinPosition = nil
      popupRow = row
      title = row.title
    }
    shortcuts = pin.map { KeyShortcut.create(character: $0) } ?? []
  }

  func updatePinMetadata(from row: PopupHistoryRow) {
    popupRow = row
    title = row.title
    shortcuts = row.pin.map { KeyShortcut.create(character: $0) } ?? []
  }

  @MainActor
  private func loadPreviewItem() async -> HistoryItem? {
    if let item { return item }
    do {
      return try await materializeForPreview?()
    } catch is CancellationError {
      return nil
    } catch {
      History.shared.logger.error("Failed to load preview payload for \(self.id): \(error.localizedDescription)")
      return nil
    }
  }

  @MainActor
  func loadThumbnailImage() async {
    let size = Self.thumbnailImageSize
    guard isImagePreviewCandidate, size.height > 0, thumbnailImage == nil else { return }
    let rendered = await renderImage(to: size)
    guard !Task.isCancelled else { return }
    thumbnailImage = rendered?.image
    if rendered != nil, popupRow?.mayHaveHandoffImage == true { resolvedHandoffImage = true }
  }

  @MainActor
  func asyncGetPreviewImage() async -> NSImage? {
    if let previewImage { return previewImage }
    let result = await renderImage(to: Self.previewImageSize)
    guard !Task.isCancelled else { return nil }
    if let result {
      if popupRow?.mayHaveHandoffImage == true { resolvedHandoffImage = true }
      previewImageDimensions = result.originalDimensions
      resolvedImageByteCount = result.originalByteCount
      didLoadImageDimensions = true
    }
    return result?.image
  }

  @MainActor
  func releaseThumbnail() {
    thumbnailImage = nil
  }

  @MainActor
  func cleanupImages() {
    releaseThumbnail()
    previewImage = nil
    PopupImageCache.shared.remove(rowID: id)
  }

  @MainActor
  static func purgeImageCache() {
    PopupImageCache.shared.removeAll()
  }

  @MainActor
  private func renderImage(to size: NSSize) async -> PopupImageCache.Rendered? {
    let key = PopupImageCache.Key(rowID: id, revision: contentRevision, width: Int(size.width), height: Int(size.height))
    return await PopupImageCache.shared.render(key: key) { [self] in
      if let item { return item.imageData }
      do {
        return try await loadArchiveImageData?()
      } catch is CancellationError {
        return nil
      } catch {
        History.shared.logger.error("Failed to load image for \(id): \(error.localizedDescription)")
        return nil
      }
    }
  }

  @MainActor
  func sizeImages() async {
    // Legacy callers/tests may explicitly request both sizes.
    previewImage = await asyncGetPreviewImage()
    thumbnailImage = await renderImage(to: Self.thumbnailImageSize)?.image
  }

  private func resolveApplicationName() -> String? {
    if isUniversalClipboard { return "iCloud" }
    guard let bundle = applicationBundleIdentifier,
          let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return nil }
    return url.deletingPathExtension().lastPathComponent
  }

  func highlight(_ query: String, _: [Range<String.Index>]) {
    let style = Defaults[.highlightMatch]
    let displayedTitle = title.shortened(to: 500).safeLayoutTitle
    let ranges = exactMatchRanges(in: displayedTitle, query: query)
    guard style != .disabled, !ranges.isEmpty else {
      attributedTitle = nil
      return
    }

    var attributedString = AttributedString(displayedTitle)
    for range in ranges {
      guard let lowerBound = AttributedString.Index(range.lowerBound, within: attributedString),
            let upperBound = AttributedString.Index(range.upperBound, within: attributedString) else { continue }

      switch style {
      case .bold:
        attributedString[lowerBound..<upperBound].font = .bold(.body)()
      case .italic:
        attributedString[lowerBound..<upperBound].font = .italic(.body)()
      case .underline:
        attributedString[lowerBound..<upperBound].underlineStyle = .single
      case .color:
        attributedString[lowerBound..<upperBound].backgroundColor = .findHighlightColor
        attributedString[lowerBound..<upperBound].foregroundColor = .black
      case .disabled:
        break
      }
    }

    attributedTitle = attributedString
  }

  @MainActor
  func togglePin() {
    updatePin(pin == nil ? History.shared.availablePins.randomElement() ?? "" : nil)
  }

  private func synchronizeItemPin() {
    _ = withObservationTracking {
      item?.pin
    } onChange: { [weak self] in
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        if let pin = self.item?.pin {
          self.shortcuts = KeyShortcut.create(character: pin)
        }
        self.synchronizeItemPin()
      }
    }
  }

  private func synchronizeItemTitle() {
    _ = withObservationTracking {
      item?.title
    } onChange: { [weak self] in
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        if let title = self.item?.title { self.title = title }
        self.synchronizeItemTitle()
      }
    }
  }
}

extension HistoryItemDecorator {
  @MainActor
  func asyncGetImageDimensions() async -> ImageDimensions? {
    if didLoadImageDimensions {
      return previewImageDimensions
    }

    if item == nil {
      _ = await asyncGetPreviewImage()
      return previewImageDimensions
    }
    guard let data = item?.imageData else { return nil }
    let extractor = imageDimensionsExtractor
    let dimensions = await Task.detached(priority: .utility) { extractor(data) }.value
    guard !Task.isCancelled else { return nil }
    previewImageDimensions = dimensions
    didLoadImageDimensions = true
    return dimensions
  }
}

@MainActor
private final class PopupImageCache {
  static let shared = PopupImageCache()
  private static let byteLimit = 32 * 1024 * 1024

  struct Key: Hashable {
    let rowID: String
    let revision: UUID
    let width: Int
    let height: Int
  }

  struct Rendered {
    let image: NSImage
    let cost: Int
    let originalDimensions: ImageDimensions?
    let originalByteCount: Int
  }

  private var entries: [Key: Rendered] = [:]
  private var leastRecentlyUsed: [Key] = []
  private var totalCost = 0
  private var tail: Task<Rendered?, Never>?
  private var tailID = UUID()
  private var queued: [UUID: (rowID: String, task: Task<Rendered?, Never>)] = [:]

  func render(key: Key, load: @escaping @MainActor () async -> Data?) async -> Rendered? {
    guard key.width > 0, key.height > 0, !Task.isCancelled else { return nil }
    if let image = cached(key) { return image }

    let predecessor = tail
    let id = UUID()
    let task = Task { () -> Rendered? in
      _ = await predecessor?.value
      defer {
        queued.removeValue(forKey: id)
        if tailID == id { tail = nil }
      }
      guard !Task.isCancelled else { return nil }
      if let image = cached(key) { return image }
      guard let data = await load(), !Task.isCancelled else { return nil }
      let size = NSSize(width: key.width, height: key.height)
      let decoded = await Task.detached(priority: .utility) {
        let image = NSImage.downsampledCGImage(data: data, to: size)
        let points = image.map { NSImage.thumbnailPointSize(data: data, thumbnail: $0, limit: size) }
        return (image, ImageDimensions(data: data), points)
      }.value
      guard !Task.isCancelled, let cgImage = decoded.0, let points = decoded.2 else { return nil }
      let rendered = Rendered(
        image: NSImage(cgImage: cgImage, size: points),
        cost: cgImage.bytesPerRow * cgImage.height,
        originalDimensions: decoded.1,
        originalByteCount: data.count
      )
      if rendered.cost <= Self.byteLimit {
        while totalCost + rendered.cost > Self.byteLimit, let oldest = leastRecentlyUsed.first {
          remove(oldest)
        }
        entries[key] = rendered
        leastRecentlyUsed.append(key)
        totalCost += rendered.cost
      }
      return rendered
    }
    tailID = id
    tail = task
    queued[id] = (key.rowID, task)
    return await withTaskCancellationHandler {
      await task.value
    } onCancel: {
      task.cancel()
    }
  }

  func remove(rowID: String) {
    for job in queued.values where job.rowID == rowID { job.task.cancel() }
    for key in leastRecentlyUsed.filter({ $0.rowID == rowID }) { remove(key) }
  }

  func removeAll() {
    for job in queued.values { job.task.cancel() }
    entries.removeAll()
    leastRecentlyUsed.removeAll()
    totalCost = 0
  }

  private func cached(_ key: Key) -> Rendered? {
    guard let rendered = entries[key] else { return nil }
    leastRecentlyUsed.removeAll { $0 == key }
    leastRecentlyUsed.append(key)
    return rendered
  }

  private func remove(_ key: Key) {
    guard let removed = entries.removeValue(forKey: key) else { return }
    totalCost -= removed.cost
    leastRecentlyUsed.removeAll { $0 == key }
  }
}
