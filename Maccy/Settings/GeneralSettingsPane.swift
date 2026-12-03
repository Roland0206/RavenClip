import SwiftUI
import Defaults
import KeyboardShortcuts
import LaunchAtLogin
import enum Settings.Settings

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
      settingsGroupHeading("Application")
      Settings.Section(title: "", bottomDivider: true) {
        LaunchAtLogin.Toggle {
          Text("LaunchAtLogin", tableName: "GeneralSettings")
        }
        .settingHelp(Text("LaunchAtLogin", tableName: "GeneralSettings"), Text("Start Maccy automatically when you sign in to macOS."))
        Toggle(isOn: $updater.automaticallyChecksForUpdates) {
          Text("CheckForUpdates", tableName: "GeneralSettings")
        }
        .settingHelp(
          Text("CheckForUpdates", tableName: "GeneralSettings"),
          Text("Check for new versions automatically.")
        )
        Button(
          action: { updater.checkForUpdates() },
          label: { Text("CheckNow", tableName: "GeneralSettings") }
        )
        .settingHelp(
          Text("CheckNow", tableName: "GeneralSettings"),
          Text("Look for an update now without changing the automatic update setting.")
        )
      }

      settingsGroupHeading("Keyboard shortcuts")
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
        .settingHelp(Text("Open", tableName: "GeneralSettings"), Text("OpenTooltip", tableName: "GeneralSettings"))
      }

      Settings.Section(label: { Text("Pin", tableName: "GeneralSettings") }) {
        KeyboardShortcuts.Recorder(for: .pin)
          .settingHelp(Text("Pin", tableName: "GeneralSettings"), Text("PinTooltip", tableName: "GeneralSettings"))
      }
      Settings.Section(label: { Text("Delete", tableName: "GeneralSettings") }
      ) {
        KeyboardShortcuts.Recorder(for: .delete)
          .settingHelp(Text("Delete", tableName: "GeneralSettings"), Text("DeleteTooltip", tableName: "GeneralSettings"))
      }
      Settings.Section(
        bottomDivider: true,
        label: { Text("ShowPreview", tableName: "GeneralSettings") }
      ) {
        KeyboardShortcuts.Recorder(for: .togglePreview)
          .settingHelp(Text("ShowPreview", tableName: "GeneralSettings"), Text("ShowPreviewTooltip", tableName: "GeneralSettings"))
      }

      settingsGroupHeading("Search and paste")
      Settings.Section(label: { Text("Search", tableName: "GeneralSettings") }) {
        Picker("", selection: $searchMode) {
          ForEach(Search.Mode.allCases) { mode in
            Text(mode.description)
          }
        }
        .labelsHidden()
        .frame(width: 180, alignment: .leading)
        .settingHelp(
          Text("Search", tableName: "GeneralSettings"),
          Text("Exact matches whole words in archive history. Fuzzy tolerates typos. Regular Expression matches patterns. Mixed tries exact, then regular expression, then fuzzy.")
        )
      }

      Settings.Section(
        bottomDivider: true,
        label: { Text("Behavior", tableName: "GeneralSettings") }
      ) {
        Defaults.Toggle(key: .pasteByDefault) {
          Text("PasteAutomatically", tableName: "GeneralSettings")
        }
        .onChange(refreshModifiers)
        .settingHelp(
          Text("PasteAutomatically", tableName: "GeneralSettings"),
          Text("Use Return to paste into the previous app instead of only copying. Automatic paste needs Accessibility permission.")
        )

        Defaults.Toggle(key: .removeFormattingByDefault) {
          Text("PasteWithoutFormatting", tableName: "GeneralSettings")
        }
        .onChange(refreshModifiers)
        .settingHelp(
          Text("PasteWithoutFormatting", tableName: "GeneralSettings"),
          Text("Use plain text for the default paste when available. This does not change the stored copy.")
        )

        Text(String(
          format: NSLocalizedString("Modifiers", tableName: "GeneralSettings", comment: ""),
          copyModifier, pasteModifier, pasteWithoutFormatting
        ))
        .fixedSize(horizontal: false, vertical: true)
        .maccySettingsMutedText()
        .controlSize(.small)
      }

      settingsGroupHeading("Temporary screenshots")
      Settings.Section(title: "", bottomDivider: true) {
        ScreenshotShelfSettingsView()
      }

      settingsGroupHeading("Notifications")
      Settings.Section(title: "") {
        if let notificationsURL = notificationsURL {
          Link(destination: notificationsURL, label: {
            Text("NotificationsAndSounds", tableName: "GeneralSettings")
          })
          .settingHelp(
            Text("NotificationsAndSounds", tableName: "GeneralSettings"),
            Text("Open macOS System Settings to manage Maccy’s notifications and sounds.")
          )
        }
      }
    }
    .maccySettingsSectionBackground(inset: 8)
    .maccySettingsViewport(width: 510)
    .maccySettingsStyle()
  }

  private func refreshModifiers(_ sender: Sendable) {
    copyModifier = HistoryItemAction.copy.modifierFlags.description
    pasteModifier = HistoryItemAction.paste.modifierFlags.description
    pasteWithoutFormatting = HistoryItemAction.pasteWithoutFormatting.modifierFlags.description
  }
}

struct SettingInfoButton: View {
  let title: Text
  let explanation: Text
  @State private var showsCard = false

  var body: some View {
    Button { showsCard.toggle() } label: {
      Image(systemName: "info.circle")
        .foregroundStyle(.secondary)
        .frame(minWidth: 22, minHeight: 22)
        .contentShape(Rectangle())
    }
    .buttonStyle(.borderless)
    .accessibilityLabel(Text("About \(title)"))
    .accessibilityHint(explanation)
    .help(explanation)
    .popover(isPresented: $showsCard, arrowEdge: .trailing) {
      VStack(alignment: .leading, spacing: 6) {
        title.font(.headline)
        explanation.fixedSize(horizontal: false, vertical: true)
      }
      .frame(width: 260, alignment: .leading)
      .padding(14)
      .accessibilityElement(children: .combine)
    }
    .onExitCommand { showsCard = false }
  }
}

func settingsGroupHeading(_ title: LocalizedStringKey) -> Settings.Section {
  Settings.Section(title: "") {
    Text(title).font(.headline).accessibilityAddTraits(.isHeader)
  }
}

extension View {
  func maccySettingsViewport(width: CGFloat) -> some View {
    let screenHeight = NSScreen.main?.visibleFrame.height ?? 830
    let maxHeight = min(720, max(280, screenHeight - 110))
    return ViewThatFits(in: .vertical) {
      self.fixedSize(horizontal: false, vertical: true)
      ScrollView { self }
    }
    .frame(width: width)
    .frame(maxHeight: maxHeight)
  }

  func settingHelp(_ title: Text, _ explanation: Text) -> some View {
    HStack(spacing: 4) {
      self
      SettingInfoButton(title: title, explanation: explanation)
    }
  }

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
