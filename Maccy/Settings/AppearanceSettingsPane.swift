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
      settingsGroupHeading("Theme and color")
      themeSection
      appearanceModeSection

      settingsGroupHeading("Window layout")
      Settings.Section(label: { Text("DisplayMode", tableName: "AppearanceSettings") }) {
        Picker("", selection: $popupDisplayMode) {
          ForEach(PopupDisplayMode.allCases) { mode in
            Text(mode.description)
          }
        }
        .labelsHidden()
        .frame(width: 141, alignment: .leading)
        .appearanceHelp("DisplayMode")
      }

      Settings.Section(label: { Text("SidebarPosition", tableName: "AppearanceSettings") }) {
        Picker("", selection: $sidebarPosition) {
          ForEach(SidebarPosition.allCases) { position in
            Text(position.description)
          }
        }
        .labelsHidden()
        .frame(width: 141, alignment: .leading)
        .disabled(popupDisplayMode != .sidebar)
        .appearanceHelp("SidebarPosition")
      }

      Settings.Section(label: { Text("SidebarSize", tableName: "AppearanceSettings") }) {
        Picker("", selection: $sidebarSize) {
          ForEach(SidebarSize.allCases) { size in
            Text(size.description)
          }
        }
        .labelsHidden()
        .frame(width: 141, alignment: .leading)
        .disabled(popupDisplayMode != .sidebar)
        .appearanceHelp("SidebarSize")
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
          .disabled(popupDisplayMode != .dialog)
          .appearanceHelp("PopupAt")

          if popupAt == .lastPosition {
            Button {
              _windowPosition.reset()
            } label: {
              Image(systemName: "arrow.uturn.backward.circle.fill")
                .imageScale(.large)
            }
            .buttonStyle(.borderless)
            .disabled(popupDisplayMode != .dialog || windowPosition == _windowPosition.defaultValue)
            .settingHelp(
              Text("PopupAtLastLocationReset", tableName: "AppearanceSettings"),
              Text("Forget the saved popup position so the next opening uses the default location.")
            )
          }
        }
      }

      Settings.Section(bottomDivider: true, label: { Text("PinTo", tableName: "AppearanceSettings") }) {
        Picker("", selection: $pinTo) {
          ForEach(PinsPosition.allCases) { position in
            Text(position.description)
          }
        }
        .labelsHidden()
        .frame(width: 141, alignment: .leading)
        .appearanceHelp("PinTo")
      }

      settingsGroupHeading("Previews and highlights")
      Settings.Section(label: { Text("ImageHeight", tableName: "AppearanceSettings") }) {
        HStack {
          TextField("", value: $imageHeight, formatter: imageHeightFormatter)
            .frame(width: 120)
          Stepper("", value: $imageHeight, in: 0...200)
            .labelsHidden()
        }
        .appearanceHelp("ImageHeight")
      }

      Settings.Section(label: { Text("PreviewDelay", tableName: "AppearanceSettings") }) {
        Defaults.Toggle(key: .autoOpenPreview) {
          Text("AutoOpenPreview", tableName: "AppearanceSettings")
        }
        .appearanceHelp("AutoOpenPreview")

        HStack {
          TextField("", value: $previewDelay, formatter: previewDelayFormatter)
            .frame(width: 120)
          Stepper("", value: $previewDelay, in: 200...100_000)
            .labelsHidden()
        }
        .disabled(!autoOpenPreview)
        .appearanceHelp("PreviewDelay")
      }

      Settings.Section(label: { Text("HighlightMatches", tableName: "AppearanceSettings") }) {
        Picker("", selection: $highlightMatch) {
          ForEach(HighlightMatch.allCases) { match in
            Text(match.description)
          }
        }
        .labelsHidden()
        .frame(width: 141, alignment: .leading)
        .appearanceHelp("HighlightMatches")
      }

      Settings.Section(title: "", bottomDivider: true) {
        Defaults.Toggle(key: .showSpecialSymbols) {
          Text("ShowSpecialSymbols", tableName: "AppearanceSettings")
        }
        .appearanceHelp("ShowSpecialSymbols")

        Defaults.Toggle(key: .showColorSwatches) {
          Text("ShowColorSwatches", tableName: "AppearanceSettings")
        }
        .appearanceHelp("ShowColorSwatches")
      }

      settingsGroupHeading("Popup controls")
      Settings.Section(title: "", bottomDivider: true) {
        HStack {
          Defaults.Toggle(key: .showSearch) {
            Text("ShowSearchField", tableName: "AppearanceSettings")
          }
          .appearanceHelp("ShowSearchField", Text("Show a search field in the history window. Typing can still start a search when the field is hidden."))

          Picker("", selection: $searchVisibility) {
            ForEach(SearchVisibility.allCases) { type in
              Text(type.description)
            }
          }
          .labelsHidden()
          .scaledToFit()
          .disabled(!showSearch)
          .controlSize(.small)
          .settingHelp(Text("Search field visibility"), Text("Choose when the search field appears: always, or only when searching."))
        }
        Defaults.Toggle(key: .showTitle) {
          Text("ShowTitleBeforeSearchField", tableName: "AppearanceSettings")
        }
        .appearanceHelp("ShowTitleBeforeSearchField", Text("Show the RavenClip title before the search field."))
        Defaults.Toggle(key: .showApplicationIcons) {
          Text("ShowApplicationIcons", tableName: "AppearanceSettings")
        }
        .appearanceHelp("ShowApplicationIcons", Text("Show the source app icon next to each history item when known."))

        Defaults.Toggle(key: .showFooter) {
          Text("ShowFooter", tableName: "AppearanceSettings")
        }
        .appearanceHelp("ShowFooter", Text("Show the action buttons at the bottom of the history window, including access to settings."))
        OpenPreferencesWarningView(showFooter: showFooter)
      }

      settingsGroupHeading("Menu bar")
      menuBarSection
    }
    .maccySettingsSectionBackground(inset: 8)
    .maccySettingsViewport(width: 710)
    .maccySettingsStyle()
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
      screens = NSScreen.screens
    }
  }

  private var menuBarSection: Settings.Section {
    Settings.Section(title: "") {
      HStack {
        Defaults.Toggle(key: .showInStatusBar) {
          Text("ShowMenuIcon", tableName: "AppearanceSettings")
        }
        .appearanceHelp("ShowMenuIcon", Text("Show RavenClip in the macOS menu bar. The keyboard shortcut still opens it when the icon is hidden."))

        Picker("", selection: $menuIcon) {
          ForEach(MenuIcon.allCases) { icon in
            Image(nsImage: icon.image)
          }
        }
        .labelsHidden()
        .scaledToFit()
        .disabled(!showInStatusBar)
        .controlSize(.small)
        .settingHelp(Text("Menu icon"), Text("Choose the symbol RavenClip displays in the menu bar."))
      }

      Defaults.Toggle(key: .showRecentCopyInMenuBar) {
        Text("ShowRecentCopyInMenuBar", tableName: "AppearanceSettings")
      }
      .appearanceHelp("ShowRecentCopyInMenuBar", Text("Show text from the latest captured item in the menu bar. Turn this off to keep it out of view."))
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
      .settingHelp(title, appearanceText("ThemeTooltip", "Choose the theme for RavenClip’s popup, Clipboard Archive, and settings."))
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
        .disabled(!theme.supportsAppearance)
        .settingHelp(title, appearanceText(
          "AppearanceModeTooltip", "System follows macOS. Light and Dark override it for RavenClip windows that support them."
        ))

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

private extension View {
  func appearanceHelp(_ key: String, _ detail: Text? = nil) -> some View {
    settingHelp(
      Text(LocalizedStringKey(key), tableName: "AppearanceSettings"),
      detail ?? Text(LocalizedStringKey(key + "Tooltip"), tableName: "AppearanceSettings")
    )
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
