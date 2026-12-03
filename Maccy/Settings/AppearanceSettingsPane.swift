import AppKit
import SwiftUI
import Defaults
import enum Settings.Settings

struct AppearanceSettingsPane: View {
  @Default(.maccyTheme) private var storedTheme
  @Default(.maccyAppearanceMode) private var appearanceMode
  @Default(.popupDisplayMode) private var popupDisplayMode
  @Default(.popupPosition) private var popupAt
  @Default(.popupScreen) private var popupScreen
  @Default(.sidebarPosition) private var sidebarPosition
  @Default(.sidebarSize) private var sidebarSize
  @Default(.pinTo) private var pinTo
  @Default(.imageMaxHeight) private var imageHeight
  @Default(.previewDelay) private var previewDelay
  @Default(.autoOpenPreview) private var autoOpenPreview
  @Default(.highlightMatch) private var highlightMatch
  @Default(.menuIcon) private var menuIcon
  @Default(.showInStatusBar) private var showInStatusBar
  @Default(.showSearch) private var showSearch
  @Default(.searchVisibility) private var searchVisibility
  @Default(.showFooter) private var showFooter
  @Default(.windowPosition) private var windowPosition
  @Default(.showApplicationIcons) private var showApplicationIcons

  @State private var screens = NSScreen.screens

  private let imageHeightFormatter: NumberFormatter = {
    let formatter = NumberFormatter()
    formatter.minimum = 0
    formatter.maximum = 200
    return formatter
  }()

  private let numberOfItemsFormatter: NumberFormatter = {
    let formatter = NumberFormatter()
    formatter.minimum = 0
    formatter.maximum = 100
    return formatter
  }()

  private let titleLengthFormatter: NumberFormatter = {
    let formatter = NumberFormatter()
    formatter.minimum = 30
    formatter.maximum = 200
    return formatter
  }()

  private let previewDelayFormatter: NumberFormatter = {
    let formatter = NumberFormatter()
    formatter.minimum = 200
    formatter.maximum = 100_000
    return formatter
  }()

  private var theme: MaccyTheme { storedTheme ?? MaccyTheme.current }

  private var themeSelection: Binding<MaccyTheme> {
    Binding(get: { theme }, set: { MaccyTheme.current = $0 })
  }

  var body: some View {
    Settings.Container(contentWidth: 650) {
      themeSection
      appearanceModeSection

      Settings.Section(label: { Text("DisplayMode", tableName: "AppearanceSettings") }) {
        Picker("", selection: $popupDisplayMode) {
          ForEach(PopupDisplayMode.allCases) { mode in
            Text(mode.description)
          }
        }
        .labelsHidden()
        .frame(width: 141, alignment: .leading)
        .help(Text("DisplayModeTooltip", tableName: "AppearanceSettings"))
      }

      Settings.Section(label: { Text("SidebarPosition", tableName: "AppearanceSettings") }) {
        Picker("", selection: $sidebarPosition) {
          ForEach(SidebarPosition.allCases) { position in
            Text(position.description)
          }
        }
        .labelsHidden()
        .frame(width: 141, alignment: .leading)
        .help(Text("SidebarPositionTooltip", tableName: "AppearanceSettings"))
        .disabled(popupDisplayMode != .sidebar)
      }

      Settings.Section(label: { Text("SidebarSize", tableName: "AppearanceSettings") }) {
        Picker("", selection: $sidebarSize) {
          ForEach(SidebarSize.allCases) { size in
            Text(size.description)
          }
        }
        .labelsHidden()
        .frame(width: 141, alignment: .leading)
        .help(Text("SidebarSizeTooltip", tableName: "AppearanceSettings"))
        .disabled(popupDisplayMode != .sidebar)
      }

      Settings.Section(label: { Text("PopupAt", tableName: "AppearanceSettings") }) {
        HStack {
          Picker("", selection: $popupAt) {
            ForEach(PopupPosition.allCases) { position in
              if position == .center || position == .lastPosition, screens.count > 1 {
                screenPicker(for: position)
              } else {
                Text(position.description)
              }
            }
          }
          .labelsHidden()
          .frame(width: 141, alignment: .leading)
          .help(Text("PopupAtTooltip", tableName: "AppearanceSettings"))
          .disabled(popupDisplayMode != .dialog)

          if popupAt == .lastPosition {
            Button {
              _windowPosition.reset()
            } label: {
              Image(systemName: "arrow.uturn.backward.circle.fill")
                .imageScale(.large)
            }
            .buttonStyle(.borderless)
            .help(Text("PopupAtLastLocationReset", tableName: "AppearanceSettings"))
            .disabled(popupDisplayMode != .dialog || windowPosition == _windowPosition.defaultValue)
          }
        }
      }

      Settings.Section(label: { Text("PinTo", tableName: "AppearanceSettings") }) {
        Picker("", selection: $pinTo) {
          ForEach(PinsPosition.allCases) { position in
            Text(position.description)
          }
        }
        .labelsHidden()
        .frame(width: 141, alignment: .leading)
        .help(Text("PinToTooltip", tableName: "AppearanceSettings"))
      }

      Settings.Section(label: { Text("ImageHeight", tableName: "AppearanceSettings") }) {
        HStack {
          TextField("", value: $imageHeight, formatter: imageHeightFormatter)
            .frame(width: 120)
            .help(Text("ImageHeightTooltip", tableName: "AppearanceSettings"))
          Stepper("", value: $imageHeight, in: 0...200)
            .labelsHidden()
        }
      }

      Settings.Section(label: { Text("PreviewDelay", tableName: "AppearanceSettings") }) {
        Defaults.Toggle(key: .autoOpenPreview) {
          Text("AutoOpenPreview", tableName: "AppearanceSettings")
        }
        .help(Text("AutoOpenPreviewTooltip", tableName: "AppearanceSettings"))

        HStack {
          TextField("", value: $previewDelay, formatter: previewDelayFormatter)
            .frame(width: 120)
            .help(Text("PreviewDelayTooltip", tableName: "AppearanceSettings"))
          Stepper("", value: $previewDelay, in: 200...100_000)
            .labelsHidden()
        }
        .disabled(!autoOpenPreview)
      }

      Settings.Section(
        bottomDivider: true,
        label: { Text("HighlightMatches", tableName: "AppearanceSettings") }
      ) {
        Picker("", selection: $highlightMatch) {
          ForEach(HighlightMatch.allCases) { match in
            Text(match.description)
          }
        }
        .labelsHidden()
        .frame(width: 141, alignment: .leading)
        .help(Text("HighlightMatchesTooltip", tableName: "AppearanceSettings"))
      }

      Settings.Section(title: "") {
        Defaults.Toggle(key: .showSpecialSymbols) {
          Text("ShowSpecialSymbols", tableName: "AppearanceSettings")
        }
        .help(Text("ShowSpecialSymbolsTooltip", tableName: "AppearanceSettings"))

        Defaults.Toggle(key: .showColorSwatches) {
          Text("ShowColorSwatches", tableName: "AppearanceSettings")
        }
        .help(Text("ShowColorSwatchesTooltip", tableName: "AppearanceSettings"))

        HStack {
          Defaults.Toggle(key: .showInStatusBar) {
            Text("ShowMenuIcon", tableName: "AppearanceSettings")
          }

          Picker("", selection: $menuIcon) {
            ForEach(MenuIcon.allCases) { icon in
              Image(nsImage: icon.image)
            }
          }
          .labelsHidden()
          .scaledToFit()
          .disabled(!showInStatusBar)
          .controlSize(.small)
        }

        Defaults.Toggle(key: .showRecentCopyInMenuBar) {
          Text("ShowRecentCopyInMenuBar", tableName: "AppearanceSettings")
        }
        HStack {
          Defaults.Toggle(key: .showSearch) {
            Text("ShowSearchField", tableName: "AppearanceSettings")
          }

          Picker("", selection: $searchVisibility) {
            ForEach(SearchVisibility.allCases) { type in
              Text(type.description)
            }
          }
          .labelsHidden()
          .scaledToFit()
          .disabled(!showSearch)
          .controlSize(.small)
        }
        Defaults.Toggle(key: .showTitle) {
          Text("ShowTitleBeforeSearchField", tableName: "AppearanceSettings")
        }
        Defaults.Toggle(key: .showApplicationIcons) {
          Text("ShowApplicationIcons", tableName: "AppearanceSettings")
        }

        Defaults.Toggle(key: .showFooter) {
          Text("ShowFooter", tableName: "AppearanceSettings")
        }
        OpenPreferencesWarningView(showFooter: showFooter)
      }
    }
    .maccySettingsSectionBackground(inset: 8)
    .maccySettingsStyle()
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
      screens = NSScreen.screens
    }
  }

  private var themeSection: Settings.Section {
    let title = appearanceText("Theme", "Theme:")
    return Settings.Section(label: { title }) {
      Picker(selection: themeSelection) {
        ForEach(MaccyTheme.allCases, id: \.self) { theme in
          Text(theme.title).tag(theme)
        }
      } label: {
        title
      }
      .labelsHidden()
      .frame(width: 141, alignment: .leading)
      .help(appearanceText("ThemeTooltip", "Choose the theme for Maccy’s popup, Clipboard Archive, and settings."))
    }
  }

  private var appearanceModeSection: Settings.Section {
    let title = appearanceText("AppearanceMode", "Appearance mode:")
    return Settings.Section(bottomDivider: true, label: { title }) {
      HStack {
        Picker(selection: $appearanceMode) {
          ForEach(MaccyAppearanceMode.allCases, id: \.self) { mode in
            Text(mode.title).tag(mode)
          }
        } label: {
          title
        }
        .labelsHidden()
        .frame(width: 141, alignment: .leading)
        .help(appearanceText(
          "AppearanceModeTooltip", "System follows macOS. Light and Dark override it for Maccy windows."
        ))
        .disabled(!theme.supportsAppearance)

        if !theme.supportsAppearance {
          appearanceText("AppearanceModeFixedDark", "This theme is always dark. Your appearance choice is kept.")
            .font(.caption)
            .maccySettingsMutedText(fallback: .secondary)
        }
      }
    }
  }

  private func appearanceText(_ key: StaticString, _ fallback: String.LocalizationValue) -> Text {
    Text(LocalizedStringResource(key, defaultValue: fallback, table: "AppearanceSettings"))
  }

  @ViewBuilder
  private func screenPicker(for position: PopupPosition) -> some View {
    let screenBinding: Binding<Int> = Binding {
      return popupScreen
    } set: {
      popupScreen = $0
      popupAt = position
    }

    Picker(selection: screenBinding) {
      Text(labelForScreen(index: 0))
        .tag(0)

      ForEach(screens.indices, id: \.self) { index in
        Text(labelForScreen(index: index + 1))
          .tag(index + 1)
      }
    } label: {
      if popupAt == position {
        Text("\(position.description) (\(labelForScreen(index: popupScreen)))")
      } else {
        Text(position.description)
      }
    }
  }

  private func labelForScreen(index screenIndex: Int) -> String {
    switch screenIndex {
    case 0:
      return String(localized: "ActiveScreen", table: "AppearanceSettings")
    case _:
      return screens[screenIndex - 1].localizedName
    }
  }
}

struct OpenPreferencesWarningView: View {
  let showFooter: Bool
  let text: LocalizedStringKey

  init(
    showFooter: Bool,
    text: LocalizedStringKey = "OpenPreferencesWarning"
  ) {
    self.showFooter = showFooter
    self.text = text
  }

  var warningOpacity: Double {
    showFooter ? 0 : 1
  }

  var body: some View {
    Text(text, tableName: "AppearanceSettings")
      .fixedSize(horizontal: false, vertical: true)
      .opacity(warningOpacity)
      .controlSize(.small)
      .maccySettingsMutedText()
  }
}

#Preview {
  AppearanceSettingsPane()
    .environment(\.locale, .init(identifier: "en"))
}
