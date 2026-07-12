import Defaults
import SwiftUI

struct HistoryListView: View {
  @Binding var searchQuery: String
  @FocusState.Binding var searchFocused: Bool

  @Environment(AppState.self) private var appState
  @Environment(ModifierFlags.self) private var modifierFlags
  @Environment(\.scenePhase) private var scenePhase

  @Default(.pinTo) private var pinTo
  @Default(.previewDelay) private var previewDelay
  @Default(.showFooter) private var showFooter
  @State private var visibleItemIDs: Set<UUID> = []

  private var pinnedItems: [HistoryItemDecorator] {
    appState.history.pinnedItems.filter(\.isVisible)
  }
  private var unpinnedItems: [HistoryItemDecorator] {
    appState.history.unpinnedItems.filter(\.isVisible)
  }
  private var showPinsSeparator: Bool {
    pinsVisible && !unpinnedItems.isEmpty
  }

  private var pinsVisible: Bool {
    return !pinnedItems.isEmpty
  }

  private var pasteStackVisible: Bool {
    if let stack = appState.history.pasteStack,
       !stack.items.isEmpty {
      return true
    }
    return false
  }

  private var topPadding: CGFloat {
    return Popup.verticalSeparatorPadding
  }

  private var bottomPadding: CGFloat {
    return showFooter
      ? Popup.verticalSeparatorPadding
      : (Popup.verticalSeparatorPadding - 1)
  }

  private func topSeparator() -> some View {
    Divider()
      .padding(.horizontal, Popup.horizontalSeparatorPadding)
      .padding(.top, Popup.verticalSeparatorPadding)
  }

  @ViewBuilder
  private func bottomSeparator() -> some View {
    Divider()
      .padding(.horizontal, Popup.horizontalSeparatorPadding)
      .padding(.bottom, Popup.verticalSeparatorPadding)
  }

  @ViewBuilder
  private func separator() -> some View {
    Divider()
      .padding(.horizontal, Popup.horizontalSeparatorPadding)
      .padding(.vertical, Popup.verticalSeparatorPadding)
  }

  var body: some View {
    let topPinsVisible = pinTo == .top && pinsVisible
    let bottomPinsVisible = pinTo == .bottom && pinsVisible
    let topSeparatorVisible = topPinsVisible || pasteStackVisible
    let bottomSeparatorVisible = bottomPinsVisible
    let scrollTopPadding = topSeparatorVisible ? Popup.verticalSeparatorPadding : topPadding
    let scrollBottomPadding = bottomSeparatorVisible ? Popup.verticalSeparatorPadding : bottomPadding

    VStack(spacing: 0) {
      if let stack = appState.history.pasteStack,
         !stack.items.isEmpty {
        PasteStackView(stack: stack)

        if topPinsVisible {
          separator()
        }
      }

      if topPinsVisible {
        PinsView(items: pinnedItems)
      }

      if topSeparatorVisible {
        topSeparator()
      }
    }
    .padding(.top, topSeparatorVisible ? topPadding : 0)
    .readHeight(appState, into: \.popup.extraTopHeight)

    ScrollView {
      ScrollViewReader { proxy in
        MultipleSelectionListView(items: unpinnedItems) { previous, item, next, index in
          HistoryItemView(
            item: item,
            previous: previous,
            next: next,
            index: index,
            shouldLoadMoreRecentRowsOnAppear: index >= max(
              unpinnedItems.count - History.recentPagePrefetchDistance,
              0
            )
          )
          .onAppear {
            visibleItemIDs.insert(item.id)
          }
          .onDisappear {
            visibleItemIDs.remove(item.id)
          }
        }
        .padding(.top, scrollTopPadding)
        .padding(.bottom, scrollBottomPadding)
        .background {
          HistoryListScrollTargetView(
            proxy: proxy,
            visibleItemIDs: visibleItemIDs
          )
        }
        .background {
          HistoryListViewportPrewarmView(
            items: unpinnedItems,
            visibleItemIDs: visibleItemIDs,
            searchQuery: searchQuery
          )
        }
        .onChange(of: scenePhase) {
          if scenePhase == .active {
            searchFocused = true
            appState.navigator.isKeyboardNavigating = true
            appState.navigator.select(item: appState.history.unpinnedItems.first ?? appState.history.pinnedItems.first)
            appState.preview.enableAutoOpen()
            appState.preview.resetAutoOpenSuppression()
            appState.preview.startAutoOpen()
          } else {
            modifierFlags.flags = []
            appState.navigator.isKeyboardNavigating = true
            appState.preview.cancelAutoOpen()
          }
        }
        // Calculate the total height inside a scroll view.
        .background {
          GeometryReader { geo in
            Color.clear
              .task(id: appState.popup.needsResize) {
                try? await Task.sleep(for: .milliseconds(10))
                guard !Task.isCancelled else { return }

                if appState.popup.needsResize {
                  appState.popup.resize(height: geo.size.height)
                }
              }
          }
        }
      }
      .contentMargins(.leading, 10, for: .scrollIndicators)
      .contentMargins(.top, scrollTopPadding, for: .scrollIndicators)
      .contentMargins(.bottom, scrollBottomPadding, for: .scrollIndicators)
    }

    VStack(spacing: 0) {
      if bottomSeparatorVisible {
        bottomSeparator()
      }

      if bottomPinsVisible {
        PinsView(items: pinnedItems)
      }
    }
    .padding(.bottom, bottomSeparatorVisible ? bottomPadding : 0)
    .readHeight(appState, into: \.popup.extraBottomHeight)
  }
}

private struct HistoryListScrollTargetView: View {
  let proxy: ScrollViewProxy
  let visibleItemIDs: Set<UUID>

  @Environment(AppState.self) private var appState

  var body: some View {
    Color.clear
      .task(id: appState.navigator.scrollTarget) {
        guard let scrollTarget = appState.navigator.scrollTarget else { return }
        guard !visibleItemIDs.contains(scrollTarget) else {
          appState.navigator.scrollTarget = nil
          return
        }

        try? await Task.sleep(for: .milliseconds(10))
        guard !Task.isCancelled else { return }

        if let selection = appState.navigator.scrollTarget {
          proxy.scrollTo(selection)
          appState.navigator.scrollTarget = nil
        }
      }
  }
}

private struct HistoryListViewportPrewarmKey: Hashable {
  var visibleItemIDs: [UUID]
  var leadSelection: UUID?
  var searchQuery: String
  var isActive: Bool
}

private struct HistoryListViewportPrewarmView: View {
  let items: [HistoryItemDecorator]
  let visibleItemIDs: Set<UUID>
  let searchQuery: String

  @Environment(AppState.self) private var appState
  @Environment(\.scenePhase) private var scenePhase

  private var visibleItems: [HistoryItemDecorator] {
    items.filter { visibleItemIDs.contains($0.id) }
  }

  private var prewarmKey: HistoryListViewportPrewarmKey {
    HistoryListViewportPrewarmKey(
      visibleItemIDs: visibleItems.map(\.id),
      leadSelection: appState.navigator.leadSelection,
      searchQuery: searchQuery,
      isActive: scenePhase == .active
    )
  }

  var body: some View {
    let key = prewarmKey

    Color.clear
      .task(id: key) {
        guard key.isActive, !visibleItems.isEmpty else { return }

        do {
          try await Task.sleep(for: .milliseconds(250))
        } catch {
          return
        }
        guard !Task.isCancelled else { return }

        for item in visibleItems.prefix(40) {
          guard !Task.isCancelled else { return }
          item.prewarmPreviewContent(includePreviewImage: item.id == key.leadSelection)
          await Task.yield()
        }
      }
  }
}
