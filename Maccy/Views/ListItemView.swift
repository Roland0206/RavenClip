import Defaults
import SwiftUI

enum SelectionAppearance {
  case none
  case topConnection
  case bottomConnection
  case topBottomConnection

  func rect(cornerRadius: CGFloat) -> some Shape {
    var cornerRadii = RectangleCornerRadii()
    switch self {
    case .none:
      cornerRadii.topLeading = cornerRadius
      cornerRadii.topTrailing = cornerRadius
      cornerRadii.bottomLeading = cornerRadius
      cornerRadii.bottomTrailing = cornerRadius
    case .topConnection:
      cornerRadii.bottomLeading = cornerRadius
      cornerRadii.bottomTrailing = cornerRadius
    case .bottomConnection:
      cornerRadii.topLeading = cornerRadius
      cornerRadii.topTrailing = cornerRadius
    case .topBottomConnection:
      break
    }
    return .rect(cornerRadii: cornerRadii)
  }
}

struct ListItemView<Title: View, ID: Hashable>: View {
  var id: ID
  var selectionId: String
  var appIcon: ApplicationImage?
  var image: NSImage?
  var accessoryImage: NSImage?
  var attributedTitle: AttributedString?
  var shortcuts: [KeyShortcut]
  var isSelected: Bool
  var selectionIndex: Int?
  var help: LocalizedStringKey?
  var selectionAppearance: SelectionAppearance = .none
  var historyAccessibilityTitle: Text?
  var isPinned = false
  var isImageItem = false
  var trailingAction: AnyView? = nil
  @ViewBuilder var title: () -> Title

  @Default(.showApplicationIcons) private var showIcons
  @Environment(AppState.self) private var appState
  @Environment(ModifierFlags.self) private var modifierFlags
  @Environment(\.ravenAppearancePalette) private var ravenPalette

  var body: some View {
    HStack(spacing: 0) {
      if showIcons, let appIcon {
        VStack {
          Spacer(minLength: 0)
          AppImageView(appImage: appIcon, size: NSSize(width: 15, height: 15))
          Spacer(minLength: 0)
        }
        .padding(.leading, 4)
        .padding(.vertical, 5)
        .accessibilityHidden(true)
      }

      Spacer()
        .frame(width: showIcons ? 5 : 10)

      if let accessoryImage {
        Image(nsImage: accessoryImage)
          .accessibilityHidden(true)
          .padding(.trailing, 5)
          .padding(.vertical, 5)
      }

      if let image {
        Image(nsImage: image)
          .accessibilityHidden(historyAccessibilityTitle != nil)
          .padding(.trailing, 5)
          .padding(.vertical, 5)
      } else {
        ListItemTitleView(attributedTitle: attributedTitle, title: title)
          .padding(.trailing, 5)
          .accessibilityHidden(historyAccessibilityTitle != nil)
      }

      Spacer()

      HStack(spacing: 5) {
        if let trailingAction {
          trailingAction
        }

        if let index = selectionIndex {
          Text("\(index + 1)")
            .font(.caption)
            .frame(minWidth: 10, alignment: .center)
            .padding(3)
            .background(
              ravenPalette?.field ?? Color.secondary.opacity(isSelected ? 0.5 : 0.8),
              in: Capsule()
            )
            .foregroundStyle(ravenPalette?.text ?? .white)
        }

        if !shortcuts.isEmpty {
          ZStack(alignment: .trailing) {
            ForEach(shortcuts) { shortcut in
              let visible = shortcut.isVisible(shortcuts, modifierFlags.flags)
              KeyboardShortcutView(shortcut: shortcut)
                .opacity(visible ? 1 : 0)
                .frame(width: visible ? nil : 0)
                .accessibilityHidden(!visible)
            }
          }
        }
      }
      .padding(.trailing, 10)
    }
    .frame(minHeight: Popup.itemHeight)
    .id(id)
    .frame(maxWidth: .infinity, alignment: .leading)
    .foregroundStyle(ravenPalette?.text ?? (isSelected ? .white : .primary))
    // macOS 26 hovering needs a nontransparent background, even for unselected rows.
    .background(isSelected ? (ravenPalette?.selection ?? Color.accentColor.opacity(0.8)) : .white.opacity(0.001))
    .overlay(alignment: .leading) {
      if isSelected, let ravenPalette, ravenPalette.selectionRailWidth > 0 {
        Capsule()
          .fill(ravenPalette.accent)
          .frame(width: ravenPalette.selectionRailWidth)
          .padding(.leading, 1)
          .padding(.vertical, 4)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
    }
    .clipShape(selectionAppearance.rect(cornerRadius: Popup.cornerRadius))
    .hoverSelectionId(selectionId)
    .help(help ?? "")
    .modifier(HistoryRowSemantics(title: historyAccessibilityTitle, selected: isSelected,
                                  pinned: isPinned, isImage: isImageItem))
  }
}

private struct HistoryRowSemantics: ViewModifier {
  var title: Text?
  let selected: Bool
  let pinned: Bool
  let isImage: Bool

  private var rowValue: Text {
    if isImage { return pinned ? Text("Pinned image") : Text("Recent image") }
    return pinned ? Text("Pinned") : Text("Recent")
  }

  func body(content: Content) -> some View {
    if let title {
      content
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("copy-history-item")
        .accessibilityLabel(title)
        .accessibilityValue(rowValue)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    } else {
      content
    }
  }
}
