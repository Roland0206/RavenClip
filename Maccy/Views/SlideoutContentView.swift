import SwiftUI

struct SlideoutContentView: View {
  @Environment(AppState.self) var appState
  @State private var displayedItem: HistoryItemDecorator?

  var body: some View {
    VStack {
      ToolbarView()

      if let item = displayedItem {
        PreviewItemView(item: item, searchQuery: appState.history.searchQuery)
      } else if let pasteStack = appState.history.pasteStack,
        appState.navigator.pasteStackSelected {
        PasteStackPreviewView(pasteStack: pasteStack)
      } else {
        EmptyView()
      }
    }
    .padding(.horizontal)
    .padding(.bottom)
    .padding(.top, Popup.verticalPadding)
    .task(id: appState.navigator.leadHistoryItem?.id) {
      let leadHistoryItem = appState.navigator.leadHistoryItem
      guard displayedItem != nil, leadHistoryItem != nil else {
        displayedItem = leadHistoryItem
        return
      }

      try? await Task.sleep(for: .milliseconds(80))
      guard !Task.isCancelled else { return }

      displayedItem = appState.navigator.leadHistoryItem
    }
  }

}
