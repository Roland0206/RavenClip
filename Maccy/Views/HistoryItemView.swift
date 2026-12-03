import Defaults
import SwiftUI

struct HistoryItemView: View {
  private static let imagePlaceholder = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)

  @Bindable var item: HistoryItemDecorator
  var previous: HistoryItemDecorator?
  var next: HistoryItemDecorator?
  var index: Int
  var shouldLoadMoreRecentRowsOnAppear = false
  var tracksScrollVisibility = false

  @State private var isInViewport = false

  private var visualIndex: Int? {
    if appState.navigator.isMultiSelectInProgress && item.selectionIndex >= 0 {
      return item.selectionIndex
    }
    return nil
  }

  private var selectionAppearance: SelectionAppearance {
    let previousSelected = previous?.isSelected ?? false
    let nextSelected = next?.isSelected ?? false
    switch (previousSelected, nextSelected) {
    case (true, false):
      return .topConnection
    case (false, true):
      return .bottomConnection
    case (true, true):
      return .topBottomConnection
    default:
      return .none
    }
  }

  @Default(.autoOpenPreview) private var autoOpenPreview
  @Default(.imageMaxHeight) private var imageMaxHeight
  @Default(.showColorSwatches) private var showColorSwatches
  @Environment(AppState.self) private var appState

  private var inlinePinVisible: Bool {
    return item.isSelected && !autoOpenPreview
  }

  private var inlinePinAction: AnyView? {
    guard inlinePinVisible else { return nil }

    return AnyView(
      ToolbarButton {
        withAnimation {
          appState.history.togglePin(item)
        }
      } label: {
        Image(systemName: item.isPinned ? "pin.slash" : "pin")
      }
      .shortcutKeyHelp(
        name: .pin,
        key: item.isPinned ? "UnpinKey" : "PinKey",
        tableName: "PreviewItemView",
        replacementKey: "pinKey"
      )
      .accessibilityLabel(item.isPinned ? "Unpin" : "Pin")
    )
  }

  private func activate() {
    if NSEvent.modifierFlags.contains(.command) && appState.multiSelectionEnabled {
      appState.navigator.addToSelection(item: item)
    } else {
      let flags = NSEvent.ModifierFlags.currentModifierFlags
      Task { appState.history.select(item, flags: flags) }
    }
  }

  private struct ThumbnailRequest: Hashable {
    let revision: UUID
    let height: Int
    let active: Bool
  }

  var body: some View {
    if #available(macOS 15.0, *), tracksScrollVisibility {
      row.onScrollVisibilityChange(threshold: 0.01) { isInViewport = $0 }
    } else {
      row.onAppear { isInViewport = true }
    }
  }

  private var accessoryImage: NSImage? {
    if item.hasImage { return Self.imagePlaceholder }
    return item.accessoryImage(showColorSwatches: showColorSwatches)
  }

  private var row: some View {
    let loadThumbnail = appState.popup.isPresented && isInViewport && imageMaxHeight > 0
    let thumbnail = imageMaxHeight > 0 ? item.thumbnailImage : nil
    return ListItemView(
      id: item.id,
      selectionId: item.id,
      appIcon: item.applicationImage,
      image: thumbnail,
      accessoryImage: thumbnail == nil ? accessoryImage : nil,
      attributedTitle: item.attributedTitle,
      shortcuts: item.shortcuts,
      isSelected: item.isSelected,
      selectionIndex: visualIndex,
      selectionAppearance: selectionAppearance,
      historyAccessibilityTitle: Text(verbatim: item.accessibilityTitle),
      isPinned: item.isPinned,
      isImageItem: item.hasImage,
      trailingAction: inlinePinAction
    ) {
      Text(verbatim: item.displayTitle)
    }
    .task(id: ThumbnailRequest(revision: item.contentRevision, height: imageMaxHeight, active: loadThumbnail)) {
      item.releaseThumbnail()
      guard loadThumbnail else { return }
      await item.loadThumbnailImage()
    }
    .onDisappear {
      isInViewport = false
      item.releaseThumbnail()
    }
    .onAppear {
      guard shouldLoadMoreRecentRowsOnAppear else { return }

      Task {
        await appState.history.loadMoreRecentRowsIfNeeded(after: item)
      }
    }
    .onTapGesture(perform: activate)
    .accessibilityAction {
      Task { appState.history.select(item, flags: []) }
    }
    .accessibilityActions {
      if let row = item.popupRow, row.isPinned, appState.history.activeArchiveStore != nil {
        Button("Edit Pin") { appState.popup.editPin(row) }
      }
    }
  }
}
