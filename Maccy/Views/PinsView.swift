import SwiftUI

struct PinsView: View {
  @Environment(AppState.self) private var appState

  var items: [HistoryItemDecorator]
  @State private var dragSession = UUID()
  @State private var moveError: String?

  private var archive: ArchivePopupHistoryStore? {
    guard appState.history.searchQuery.isEmpty, items.count == appState.history.pinnedItems.count else { return nil }
    return appState.history.activeArchiveStore
  }

  var body: some View {
    MultipleSelectionListView(items: items) { previous, item, next, index in
      let row = HistoryItemView(item: item, previous: previous, next: next, index: index)
      if let archive, items.count > 1 {
        HStack(spacing: 0) {
          Image(systemName: "line.3.horizontal")
            .foregroundStyle(.secondary)
            .frame(width: 20)
            .contentShape(Rectangle())
            .draggable(dragToken(for: item.id))
            .help("Drag to reorder pin")
            .accessibilityHidden(true)
          row
        }
        .dropDestination(for: String.self) { tokens, _ in
          guard tokens.count == 1, let token = tokens.first,
                let from = items.firstIndex(where: { dragToken(for: $0.id) == token }) else { return false }
          return move(from: from, to: index, in: archive)
        }
        .accessibilityActions {
          if index > 0 {
            Button("Move Pin Up") { _ = move(from: index, to: index - 1, in: archive) }
          }
          if index + 1 < items.count {
            Button("Move Pin Down") { _ = move(from: index, to: index + 1, in: archive) }
          }
        }
        .contextMenu { pinMenu(item: item, index: index, archive: archive) }
      } else {
        row.contextMenu { pinMenu(item: item, index: index, archive: nil) }
      }
    }
    .overlay(alignment: .bottomTrailing) {
      if let moveError {
        Text(moveError).font(.caption).padding(5).background(.regularMaterial)
          .accessibilityAddTraits(.updatesFrequently)
          .onTapGesture { self.moveError = nil }
      }
    }
  }

  @ViewBuilder
  private func pinMenu(item: HistoryItemDecorator, index: Int, archive: ArchivePopupHistoryStore?) -> some View {
    if let row = item.popupRow, appState.history.activeArchiveStore != nil {
      Button("Edit Pin") { appState.popup.editPin(row) }
    }
    if let archive {
      Button("Move Pin Up") { _ = move(from: index, to: index - 1, in: archive) }.disabled(index == 0)
      Button("Move Pin Down") { _ = move(from: index, to: index + 1, in: archive) }.disabled(index == items.count - 1)
    }
  }

  private func dragToken(for id: String) -> String { "\(dragSession.uuidString):\(id)" }

  private func move(from sourceIndex: Int, to targetIndex: Int, in archive: ArchivePopupHistoryStore) -> Bool {
    guard sourceIndex != targetIndex,
          items.indices.contains(sourceIndex), items.indices.contains(targetIndex) else { return false }
    var rows = items.compactMap(\.popupRow)
    guard rows.count == items.count else { return false }
    let source = rows.remove(at: sourceIndex)
    rows.insert(source, at: targetIndex)
    do {
      try archive.reorderPins(rows)
      appState.history.refreshArchivePins(try archive.pinnedRows())
      moveError = nil
      return true
    } catch {
      moveError = error.localizedDescription
      return false
    }
  }
}

struct ArchivePinEditor: View {
  let row: PopupHistoryRow
  let store: ArchivePopupHistoryStore
  let onSave: ([PopupHistoryRow]) -> Void
  let onClose: (() -> Void)?

  @Environment(\.dismiss) private var dismiss
  @FocusState private var nameFocused: Bool
  @State private var alias: String
  @State private var shortcut: String
  @State private var options: [String] = []
  @State private var error: String?
  @State private var isReady = false

  init(
    row: PopupHistoryRow, store: ArchivePopupHistoryStore,
    onClose: (() -> Void)? = nil, onSave: @escaping ([PopupHistoryRow]) -> Void
  ) {
    self.row = row
    self.store = store
    self.onSave = onSave
    self.onClose = onClose
    _alias = State(initialValue: row.pinTitle ?? "")
    _shortcut = State(initialValue: row.pin ?? "")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Edit Pin").font(.headline).accessibilityAddTraits(.isHeader)
      TextField("Name", text: $alias, prompt: Text(row.originalTitle.safeLayoutTitle))
        .focused($nameFocused)
      Picker("Shortcut", selection: $shortcut) {
        Text("None").tag("")
        ForEach(options, id: \.self) { key in Text(key.uppercased()).tag(key) }
      }
      Text("Changes the pin’s label and shortcut, not what it copies or pastes.")
        .font(.caption).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      if let error {
        Text(error).font(.caption).foregroundStyle(.red).accessibilityAddTraits(.updatesFrequently)
      }
      HStack {
        Spacer()
        Button("Cancel", role: .cancel, action: close).keyboardShortcut(.cancelAction)
        Button("Save", action: save).keyboardShortcut(.defaultAction)
          .disabled(!isReady)
      }
    }
    .padding(16)
    .frame(maxWidth: 340)
    .defaultFocus($nameFocused, true)
    .task {
      do {
        let assigned = try store.assignedPins()
        let available = HistoryItem.availablePins(excluding: assigned)
          .filter { !KeyShortcut.create(character: $0).isEmpty }
        options = shortcut.isEmpty || available.contains(shortcut) ? available : [shortcut] + available
        isReady = true
      } catch {
        self.error = error.localizedDescription
      }
    }
  }

  private func save() {
    do {
      try store.editPin(row, shortcut: shortcut, alias: alias)
      onSave(try store.pinnedRows())
      close()
    } catch {
      self.error = error.localizedDescription
    }
  }

  private func close() {
    if let onClose { onClose() } else { dismiss() }
  }
}
