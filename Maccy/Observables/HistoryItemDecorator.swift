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
  while searchStart < text.endIndex,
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
    guard let firstMatch = exactMatchRanges(in: text, query: query).first else {
      self.text = text.shortened(to: Self.maximumLength)
      matchRanges = []
      return
    }

    let visibleText = Self.window(in: text, around: firstMatch)
    self.text = visibleText
    matchRanges = exactMatchRanges(in: visibleText, query: query).map { NSRange($0, in: visibleText) }
  }

  private static func window(in text: String, around match: Range<String.Index>) -> String {
    let textLength = text.count
    let matchOffset = text.distance(from: text.startIndex, to: match.lowerBound)
    let matchLength = text.distance(from: match.lowerBound, to: match.upperBound)
    let windowLength = max(maximumLength, matchLength)
    guard textLength > windowLength else { return text }

    let leadingContext = (windowLength - matchLength) / 2
    let startOffset = min(max(0, matchOffset - leadingContext), textLength - windowLength)
    let startIndex = text.index(text.startIndex, offsetBy: startOffset)
    let endIndex = text.index(startIndex, offsetBy: windowLength)
    return String(text[startIndex..<endIndex])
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

  let id = UUID()

  var title: String = ""
  var attributedTitle: AttributedString?

  var isVisible: Bool = true
  var selectionIndex: Int = -1
  var isSelected: Bool {
    return selectionIndex != -1
  }
  var shortcuts: [KeyShortcut] = []
  let hasImage: Bool

  // Content-backed cached values are safe because duplicate-merge creates a new decorator.
  @ObservationIgnored private lazy var cachedApplication: String? = resolveApplicationName()
  var application: String? { cachedApplication }

  @ObservationIgnored private lazy var cachedPreviewSourceText = item.previewableText
  @ObservationIgnored private lazy var cachedPreviewText = cachedPreviewSourceText.shortened(
    to: PreviewSearchContent.maximumLength
  )
  var previewText: String { cachedPreviewText }

  func previewSearchContent(query: String) -> PreviewSearchContent {
    PreviewSearchContent(text: cachedPreviewSourceText, query: query)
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

  // Image metadata follows decorator identity; content replacement creates a new decorator.
  @ObservationIgnored private let imageDimensionsExtractor: ImageDimensionsExtractor
  @ObservationIgnored private var imageDimensionsTask: Task<ImageDimensions?, Never>?
  @ObservationIgnored private var cachedImageDimensions: ImageDimensions?
  @ObservationIgnored private var didLoadImageDimensions = false
  @ObservationIgnored var previewImageGenerationTask: Task<(), Error>?
  @ObservationIgnored var thumbnailImageGenerationTask: Task<(), Error>?
  var previewImage: NSImage?
  var thumbnailImage: NSImage?
  var applicationImage: ApplicationImage

  var isPinned: Bool { item.pin != nil }
  var isUnpinned: Bool { item.pin == nil }

  func hash(into hasher: inout Hasher) {
    // We need to hash title and attributedTitle, so SwiftUI knows it needs to update the view if they chage
    hasher.combine(id)
    hasher.combine(title)
    hasher.combine(attributedTitle)
  }

  private(set) var item: HistoryItem

  init(
    _ item: HistoryItem,
    shortcuts: [KeyShortcut] = [],
    accessoryImageGenerator: @escaping AccessoryImageGenerator = { ColorImage.from($0) },
    imageDimensionsExtractor: @escaping ImageDimensionsExtractor = { ImageDimensions(data: $0) }
  ) {
    self.item = item
    self.shortcuts = shortcuts
    self.title = item.title
    self.hasImage = item.imageData != nil
    self.accessoryImageGenerator = accessoryImageGenerator
    self.imageDimensionsExtractor = imageDimensionsExtractor
    self.applicationImage = ApplicationImageCache.shared.getImage(item: item)

    synchronizeItemPin()
    synchronizeItemTitle()
  }

  @MainActor
  func ensureThumbnailImage() {
    guard hasImage else {
      return
    }
    guard thumbnailImage == nil else {
      return
    }
    guard thumbnailImageGenerationTask == nil else {
      return
    }
    thumbnailImageGenerationTask = Task { [weak self] in
      await self?.generateThumbnailImage()
    }
  }

  @MainActor
  func ensurePreviewImage() {
    guard hasImage else {
      return
    }
    guard previewImage == nil else {
      return
    }
    guard previewImageGenerationTask == nil else {
      return
    }
    previewImageGenerationTask = Task { [weak self] in
      await self?.generatePreviewImage()
    }
  }

  @MainActor
  func prewarmPreviewContent(includePreviewImage: Bool = false) {
    _ = previewText
    _ = application

    if hasImage {
      ensureThumbnailImage()
      if includePreviewImage {
        ensurePreviewImage()
      }
    } else {
      _ = accessoryImage(showColorSwatches: Defaults[.showColorSwatches])
    }
  }

  @MainActor
  func asyncGetPreviewImage() async -> NSImage? {
    if let image = previewImage {
      return image
    }
    ensurePreviewImage()
    _ = await previewImageGenerationTask?.result
    return previewImage
  }

  func cancelPreviewImageGeneration() {
    previewImageGenerationTask?.cancel()
    previewImageGenerationTask = nil
  }

  @MainActor
  func cleanupImages() {
    thumbnailImageGenerationTask?.cancel()
    previewImageGenerationTask?.cancel()
    thumbnailImageGenerationTask = nil
    previewImageGenerationTask = nil
    thumbnailImage?.recache()
    previewImage?.recache()
    thumbnailImage = nil
    previewImage = nil
  }

  @MainActor
  private func generateThumbnailImage() async {
    thumbnailImage = await downsampleImage(to: HistoryItemDecorator.thumbnailImageSize)
  }

  @MainActor
  private func generatePreviewImage() async {
    previewImage = await downsampleImage(to: HistoryItemDecorator.previewImageSize)
  }

  @MainActor
  private func downsampleImage(to targetSize: NSSize) async -> NSImage? {
    guard let data = item.imageData else {
      return nil
    }

    let image = await Task.detached(priority: .userInitiated) {
      NSImage.downsampled(data: data, to: targetSize)
    }.value

    guard !Task.isCancelled else {
      return nil
    }

    return image
  }

  @MainActor
  func sizeImages() async {
    await generatePreviewImage()
    await generateThumbnailImage()
  }

  private func resolveApplicationName() -> String? {
    if item.universalClipboard {
      return "iCloud"
    }

    guard let bundle = item.application,
      let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
    else {
      return nil
    }

    return url.deletingPathExtension().lastPathComponent
  }

  func highlight(_ query: String, _: [Range<String.Index>]) {
    let style = Defaults[.highlightMatch]
    let displayedTitle = title.shortened(to: 500)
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
    if item.pin != nil {
      item.pin = nil
    } else {
      let pin = HistoryItem.randomAvailablePin
      item.pin = pin
    }
  }

  private func synchronizeItemPin() {
    _ = withObservationTracking {
      item.pin
    } onChange: {
      DispatchQueue.main.async {
        if let pin = self.item.pin {
          self.shortcuts = KeyShortcut.create(character: pin)
        }
        self.synchronizeItemPin()
      }
    }
  }

  private func synchronizeItemTitle() {
    _ = withObservationTracking {
      item.title
    } onChange: {
      DispatchQueue.main.async {
        self.title = self.item.title
        self.synchronizeItemTitle()
      }
    }
  }
}

extension HistoryItemDecorator {
  @MainActor
  func asyncGetImageDimensions() async -> ImageDimensions? {
    if didLoadImageDimensions {
      return cachedImageDimensions
    }

    if imageDimensionsTask == nil {
      guard let data = item.imageData else {
        didLoadImageDimensions = true
        return nil
      }
      let extractor = imageDimensionsExtractor
      imageDimensionsTask = Task.detached(priority: .utility) {
        extractor(data)
      }
    }

    guard let task = imageDimensionsTask else { return nil }
    let dimensions = await task.value
    cachedImageDimensions = dimensions
    didLoadImageDimensions = true
    imageDimensionsTask = nil
    return dimensions
  }
}
