import AppKit
import Defaults
import KeyboardShortcuts
import SwiftUI

struct PreviewItemView: View {
  var item: HistoryItemDecorator
  var searchQuery = ""

  @Environment(\.ravenAppearancePalette) private var ravenPalette

  @ViewBuilder
  func previewImage(content: () -> some View) -> some View {
    content()
      .aspectRatio(contentMode: .fit)
      .clipShape(.rect(cornerRadius: 5))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if item.isImagePreviewCandidate {
        AsyncView<NSImage?, _, _>(id: item.contentRevision) {
          return await item.asyncGetPreviewImage()
        } content: { image in
          if let image = image {
            previewImage {
              Image(nsImage: image)
                .resizable()
            }
          } else if item.popupRow?.mayHaveHandoffImage == true, item.popupRow?.imageContent == nil {
            SearchablePreviewTextView(item: item, query: searchQuery)
              .id(item.contentRevision)
          } else {
            previewImage {
              ZStack {
                (ravenPalette?.section ?? Color.gray.opacity(0.3))
                  .frame(
                    idealWidth: HistoryItemDecorator.previewImageSize.width,
                    idealHeight: HistoryItemDecorator.previewImageSize.height
                  )
                Image(systemName: "photo.badge.exclamationmark")
                  .symbolRenderingMode(.multicolor)
                  .frame(alignment: .center)
              }
            }
          }
        } placeholder: {
          previewImage {
            ZStack {
              (ravenPalette?.section ?? Color.gray.opacity(0.3))
                .frame(
                  idealWidth: HistoryItemDecorator.previewImageSize.width,
                  idealHeight: HistoryItemDecorator.previewImageSize.height
                )
              ProgressView()
                .frame(alignment: .center)
            }
          }
        }
      } else {
        SearchablePreviewTextView(item: item, query: searchQuery)
          .id(item.contentRevision)
      }

      Spacer(minLength: 0)

      Divider()
        .overlay {
          if let ravenPalette { ravenPalette.frameEdge }
        }
        .padding(.vertical)

      metadata
        .foregroundColor(ravenPalette?.mutedText)
    }
    .controlSize(.small)
  }

  private var metadata: some View {
    Group {
      if let application = item.application {
        HStack(spacing: 3) {
          Text("Application", tableName: "PreviewItemView")
          AppImageView(
            appImage: item.applicationImage,
            size: NSSize(width: 11, height: 11)
          )
          Text(application)
        }
      }

      if item.hasImage, let dimensions = item.previewImageDimensions {
        HStack(spacing: 3) {
          Text("Dimensions", tableName: "PreviewItemView")
          Text(dimensions.displayValue)
        }
      }

      if item.hasImage, let size = item.imageSize {
        HStack(spacing: 3) {
          Text("Size", tableName: "PreviewItemView")
          Text(size)
        }
      }

      HStack(spacing: 3) {
        Text("FirstCopyTime", tableName: "PreviewItemView")
        Text(item.firstCopiedAt, style: .date)
        Text(item.firstCopiedAt, style: .time)
      }

      HStack(spacing: 3) {
        Text("LastCopyTime", tableName: "PreviewItemView")
        Text(item.lastCopiedAt, style: .date)
        Text(item.lastCopiedAt, style: .time)
      }

      HStack(spacing: 3) {
        Text("NumberOfCopies", tableName: "PreviewItemView")
        Text(String(item.numberOfCopies))
      }
    }
  }
}

private struct SearchablePreviewTextView: View {
  let item: HistoryItemDecorator
  let query: String

  private struct Request: Hashable {
    let itemID: UUID
    let query: String
  }

  @State private var content = PreviewSearchContent(text: "", query: "")
  @State private var displayedItemID: UUID?

  var body: some View {
    PreviewTextView(content: content)
      .task(id: Request(itemID: item.contentRevision, query: query)) {
        // Keep typing independent of scanning and highlighting large clipboard entries.
        if displayedItemID == item.contentRevision {
          do {
            try await Task.sleep(for: .milliseconds(100))
          } catch {
            return
          }
        }
        guard !Task.isCancelled, let result = await item.loadPreviewSearchContent(query: query) else { return }
        content = result
        displayedItemID = item.contentRevision
      }
  }
}

private struct PreviewTextView: NSViewRepresentable {
  let content: PreviewSearchContent

  @Default(.highlightMatch) private var highlightMatch
  @Environment(\.ravenAppearancePalette) private var ravenPalette

  final class Coordinator {
    var content: PreviewSearchContent?
    var highlightMatch: HighlightMatch?
    var textColor: NSColor?
    var updateID = 0
  }

  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  func makeNSView(context: Context) -> NSScrollView {
    let scrollView = NSScrollView()
    scrollView.autohidesScrollers = true
    scrollView.borderType = .noBorder
    scrollView.drawsBackground = false
    scrollView.hasVerticalScroller = true

    let textView = NSTextView()
    textView.autoresizingMask = [.width]
    textView.drawsBackground = false
    textView.isEditable = false
    textView.isHorizontallyResizable = false
    textView.isSelectable = true
    textView.isVerticallyResizable = true
    textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    textView.textContainer?.widthTracksTextView = true
    textView.textContainerInset = .zero
    scrollView.documentView = textView
    return scrollView
  }

  func updateNSView(_ scrollView: NSScrollView, context: Context) {
    let textColor = ravenPalette.map { NSColor($0.text) } ?? .labelColor
    let contentChanged = context.coordinator.content != content || context.coordinator.highlightMatch != highlightMatch
    guard contentChanged || context.coordinator.textColor != textColor,
          let textView = scrollView.documentView as? NSTextView else { return }

    context.coordinator.content = content
    context.coordinator.highlightMatch = highlightMatch
    context.coordinator.textColor = textColor
    guard contentChanged else {
      if let storage = textView.textStorage, storage.length > 0 {
        storage.beginEditing()
        storage.addAttribute(.foregroundColor, value: textColor, range: NSRange(location: 0, length: storage.length))
        if highlightMatch == .color { applyHighlights(to: storage) }
        storage.endEditing()
      }
      return
    }

    textView.textStorage?.setAttributedString(attributedText(textColor: textColor))
    context.coordinator.updateID += 1
    let updateID = context.coordinator.updateID
    DispatchQueue.main.async {
      guard context.coordinator.updateID == updateID else { return }
      if let firstMatchRange = content.firstMatchRange {
        textView.scrollRangeToVisible(firstMatchRange)
      } else {
        textView.scrollToBeginningOfDocument(nil)
      }
    }
  }

  private func attributedText(textColor: NSColor) -> NSAttributedString {
    let bodyFont = NSFont.preferredFont(forTextStyle: .body)
    let attributedText = NSMutableAttributedString(
      string: content.text,
      attributes: [
        .font: bodyFont,
        .foregroundColor: textColor
      ]
    )
    applyHighlights(to: attributedText)
    return attributedText
  }

  private func applyHighlights(to text: NSMutableAttributedString) {
    let attributes: [NSAttributedString.Key: Any] = switch highlightMatch {
    case .disabled:
      [:]
    case .color:
      [.backgroundColor: NSColor.findHighlightColor, .foregroundColor: NSColor.black]
    case .bold:
      [.font: NSFontManager.shared.convert(NSFont.preferredFont(forTextStyle: .body), toHaveTrait: .boldFontMask)]
    case .italic:
      [.font: NSFontManager.shared.convert(NSFont.preferredFont(forTextStyle: .body), toHaveTrait: .italicFontMask)]
    case .underline:
      [.underlineStyle: NSUnderlineStyle.single.rawValue]
    }
    for range in content.matchRanges {
      text.addAttributes(attributes, range: range)
    }
  }
}
