import SwiftUI
import Defaults
import KeyboardShortcuts
import LaunchAtLogin
import Settings

struct GeneralSettingsPane: View {
  private let notificationsURL = URL(
    string: "x-apple.systempreferences:com.apple.preference.notifications?id=\(Bundle.main.bundleIdentifier ?? "")"
  )

  @Default(.searchMode) private var searchMode

  @State private var copyModifier = HistoryItemAction.copy.modifierFlags.description
  @State private var pasteModifier = HistoryItemAction.paste.modifierFlags.description
  @State private var pasteWithoutFormatting = HistoryItemAction.pasteWithoutFormatting.modifierFlags.description

  @State private var updater = SoftwareUpdater()

  var body: some View {
    Settings.Container(contentWidth: 450) {
      Settings.Section(title: "", bottomDivider: true) {
        LaunchAtLogin.Toggle {
          Text("LaunchAtLogin", tableName: "GeneralSettings")
        }
        Toggle(isOn: $updater.automaticallyChecksForUpdates) {
          Text("CheckForUpdates", tableName: "GeneralSettings")
        }
        Button(
          action: { updater.checkForUpdates() },
          label: { Text("CheckNow", tableName: "GeneralSettings") }
        )
      }

      Settings.Section(label: { Text("Open", tableName: "GeneralSettings") }) {
        KeyboardShortcuts.Recorder(for: .popup, onChange: { newShortcut in
          if newShortcut == nil {
            // No shortcut is recorded. Remove keys monitor
            AppState.shared.popup.deinitEventsMonitor()
          } else {
            // User is using shortcut. Ensure keys monitor is initialized
            AppState.shared.popup.initEventsMonitor()
          }
        })
          .help(Text("OpenTooltip", tableName: "GeneralSettings"))
      }

      Settings.Section(label: { Text("Pin", tableName: "GeneralSettings") }) {
        KeyboardShortcuts.Recorder(for: .pin)
          .help(Text("PinTooltip", tableName: "GeneralSettings"))
      }
      Settings.Section(label: { Text("Delete", tableName: "GeneralSettings") }
      ) {
        KeyboardShortcuts.Recorder(for: .delete)
          .help(Text("DeleteTooltip", tableName: "GeneralSettings"))
      }
      Settings.Section(
        bottomDivider: true,
        label: { Text("ShowPreview", tableName: "GeneralSettings") }
      ) {
        KeyboardShortcuts.Recorder(for: .togglePreview)
          .help(Text("ShowPreviewTooltip", tableName: "GeneralSettings"))
      }

      Settings.Section(
        bottomDivider: true,
        label: { Text("Search", tableName: "GeneralSettings") }
      ) {
        Picker("", selection: $searchMode) {
          ForEach(Search.Mode.allCases) { mode in
            Text(mode.description)
          }
        }
        .labelsHidden()
        .frame(width: 180, alignment: .leading)
      }

      Settings.Section(
        bottomDivider: true,
        label: { Text("Behavior", tableName: "GeneralSettings") }
      ) {
        Defaults.Toggle(key: .pasteByDefault) {
          Text("PasteAutomatically", tableName: "GeneralSettings")
        }
        .onChange(refreshModifiers)
        .fixedSize()

        Defaults.Toggle(key: .removeFormattingByDefault) {
          Text("PasteWithoutFormatting", tableName: "GeneralSettings")
        }
        .onChange(refreshModifiers)
        .fixedSize()

        Text(String(
          format: NSLocalizedString("Modifiers", tableName: "GeneralSettings", comment: ""),
          copyModifier, pasteModifier, pasteWithoutFormatting
        ))
        .fixedSize(horizontal: false, vertical: true)
        .maccySettingsMutedText()
        .controlSize(.small)
      }

      Settings.Section(bottomDivider: true, label: { Text("Screenshots") }) {
        ScreenshotShelfSettingsView()
      }

      Settings.Section(title: "") {
        if let notificationsURL = notificationsURL {
          Link(destination: notificationsURL, label: {
            Text("NotificationsAndSounds", tableName: "GeneralSettings")
          })
        }
      }
    }
    .maccySettingsSectionBackground(inset: 8)
    .maccySettingsStyle()
  }

  private func refreshModifiers(_ sender: Sendable) {
    copyModifier = HistoryItemAction.copy.modifierFlags.description
    pasteModifier = HistoryItemAction.paste.modifierFlags.description
    pasteWithoutFormatting = HistoryItemAction.pasteWithoutFormatting.modifierFlags.description
  }
}

extension View {
  func maccySettingsStyle(themesText: Bool = true) -> some View {
    modifier(MaccySettingsStyle(themesText: themesText))
  }

  func maccySettingsSectionBackground(inset: CGFloat) -> some View {
    background { MaccySettingsSectionBackground(inset: inset) }
  }

  func maccySettingsListSurface() -> some View {
    modifier(MaccySettingsListSurface())
  }

  func maccySettingsMutedText(fallback: Color = .gray) -> some View {
    modifier(MaccySettingsMutedText(fallback: fallback))
  }
}

private struct MaccySettingsStyle: ViewModifier {
  @RavenAppearance private var palette
  let themesText: Bool

  func body(content: Content) -> some View {
    content
      .tint(palette?.accent)
      .foregroundColor(themesText ? palette?.text : nil)
      .background { palette?.surface }
      .environment(\.ravenAppearancePalette, palette)
  }
}

private struct MaccySettingsSectionBackground: View {
  @Environment(\.ravenAppearancePalette) private var palette
  let inset: CGFloat

  var body: some View {
    if let palette {
      RoundedRectangle(cornerRadius: 10)
        .fill(palette.section)
        .padding(inset)
    }
  }
}

private struct MaccySettingsListSurface: ViewModifier {
  @Environment(\.ravenAppearancePalette) private var palette

  func body(content: Content) -> some View {
    content
      .scrollContentBackground(palette == nil ? .automatic : .hidden)
      .alternatingRowBackgrounds(palette == nil ? .automatic : .disabled)
      .background { palette?.field }
  }
}

private struct MaccySettingsMutedText: ViewModifier {
  @Environment(\.ravenAppearancePalette) private var palette
  let fallback: Color

  func body(content: Content) -> some View {
    content.foregroundStyle(palette?.mutedText ?? fallback)
  }
}

#Preview {
  GeneralSettingsPane()
    .environment(\.locale, .init(identifier: "en"))
}
