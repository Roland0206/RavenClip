import Defaults
import KeyboardShortcuts
import SwiftUI

private struct KeyboardShortcutHelpModifier: ViewModifier {
  let name: KeyboardShortcuts.Name
  let key: String
  let tableName: String
  let comment: String = ""
  let replacementKey: String

  func body(content: Content) -> some View {
    if let shortcut = KeyboardShortcuts.Shortcut(name: name) {
      content
        .help(
          Text(
            NSLocalizedString(key, tableName: tableName, comment: comment)
              .replacingOccurrences(
                of: "{\(replacementKey)}",
                with: shortcut.description
              )
          )
        )
    } else {
      content
    }
  }
}

struct ToolbarButton<Label: View>: View {
  @Environment(AppState.self) private var appState

  let action: @MainActor () -> Void
  let label: () -> Label

  var body: some View {
    Button(action: action) {
      label()
    }
    .buttonStyle(.plain)
    .frame(height: 23)
    .onHover(perform: { inside in
      if let window = appState.appDelegate?.panel {
        window.isMovableByWindowBackground = !inside
      }
    })
  }

  func shortcutKeyHelp(
    name: KeyboardShortcuts.Name,
    key: String,
    tableName: String,
    replacementKey: String
  ) -> some View {
    self.modifier(
      KeyboardShortcutHelpModifier(
        name: name,
        key: key,
        tableName: tableName,
        replacementKey: replacementKey
      )
    )
  }

}

struct CopyExtractedTextAction {
  let selection: Selection<HistoryItemDecorator>

  private var selectedImageItem: HistoryItemDecorator? {
    guard selection.count == 1,
          let item = selection.first,
          item.hasImage else {
      return nil
    }

    return item
  }

  var isVisible: Bool { selectedImageItem != nil }

  var text: String? {
    guard let item = selectedImageItem else { return nil }

    let trimmedText = item.unaliasedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmedText.isEmpty ? nil : item.unaliasedTitle
  }

  var isDisabled: Bool { text == nil }

  @MainActor
  func perform() {
    guard let text else { return }
    Clipboard.shared.copyInMaccy(text)
  }
}

struct ToolbarView: View {
  @State private var appState = AppState.shared

  @Namespace var unionNamespace

  enum Section: Hashable {
    case itemOptions
  }

  private var shouldUnpin: Bool {
    return appState.navigator.selection.items.allSatisfy { $0.isPinned }
  }

  private var pinActionDisabled: Bool {
    return appState.navigator.selection.items.contains { $0.isPinned }
      && appState.navigator.selection.items.contains { !$0.isPinned }
  }

  private var copyExtractedTextAction: CopyExtractedTextAction {
    CopyExtractedTextAction(selection: appState.navigator.selection)
  }

  var body: some View {
    HStack {
      if !appState.navigator.selection.isEmpty {
        Spacer()

        if copyExtractedTextAction.isVisible {
          ToolbarButton {
            copyExtractedTextAction.perform()
          } label: {
            Label {
              Text("CopyExtractedText", tableName: "PreviewItemView")
            } icon: {
              Image(systemName: "text.viewfinder")
            }
            .labelStyle(.iconOnly)
          }
          .help(Text("CopyExtractedText", tableName: "PreviewItemView"))
          .accessibilityLabel(Text("CopyExtractedText", tableName: "PreviewItemView"))
          .disabled(copyExtractedTextAction.isDisabled)
        }

        ToolbarButton {
          withAnimation {
            appState.togglePin()
          }
        } label: {
          if (appState.navigator.selection.items.allSatisfy { $0.isPinned }) {
            Image(systemName: "pin.slash")
          } else {
            Image(systemName: "pin")
          }
        }
        .shortcutKeyHelp(
          name: .pin,
          key: shouldUnpin ? "UnpinKey" : "PinKey",
          tableName: "PreviewItemView",
          replacementKey: "pinKey"
        )
        .accessibilityLabel(shouldUnpin ? "Unpin" : "Pin")
        .disabled(pinActionDisabled)

        if appState.history.activeArchiveStore != nil, appState.navigator.selection.count == 1,
           let row = appState.navigator.leadHistoryItem?.popupRow, row.isPinned {
          ToolbarButton {
            appState.popup.editPin(row)
          } label: {
            Label("Edit Pin", systemImage: "pin.circle").labelStyle(.iconOnly)
          }
          .help("Edit Pin")
          .accessibilityLabel("Edit Pin")
        }

        ToolbarButton {
          appState.deleteSelection()
        } label: {
          Image(systemName: "trash")
        }
        .shortcutKeyHelp(
          name: .delete,
          key: "DeleteKey",
          tableName: "PreviewItemView",
          replacementKey: "deleteKey"
        )
        .accessibilityLabel("Delete")
      }

      if appState.navigator.pasteStackSelected {
        ToolbarButton {
          appState.removePasteStack()
        } label: {
          Image(systemName: "stop")
        }
        .accessibilityLabel("Stop Paste Stack")
      }
    }
  }
}
