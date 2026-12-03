import Defaults
import SwiftData
import SwiftUI

enum MaccyTheme: String, CaseIterable, Defaults.Serializable {
  case native, raven, fjord, paper, ghostTypeCharcoal, brownPlum

  static var current: Self {
    get { resolve(Defaults[.maccyTheme], useRavenAppearance: Defaults[.useRavenAppearance]) }
    set { Defaults[.maccyTheme] = newValue }
  }

  var title: String {
    switch self {
    case .native: String(localized: "Native")
    case .raven: "Raven"
    case .fjord: "Fjord"
    case .paper: "Paper"
    case .ghostTypeCharcoal: "Ghost Type Charcoal"
    case .brownPlum: "Brown Plum"
    }
  }

  var supportsAppearance: Bool {
    switch self {
    case .native, .raven, .fjord, .paper: true
    case .ghostTypeCharcoal, .brownPlum: false
    }
  }

  func effectiveMode(_ preference: MaccyAppearanceMode) -> MaccyAppearanceMode {
    supportsAppearance ? preference : .dark
  }

  fileprivate static func resolve(_ selection: Self?, useRavenAppearance: Bool) -> Self {
    selection ?? (useRavenAppearance ? .raven : .native)
  }
}

enum MaccyAppearanceMode: String, CaseIterable, Defaults.Serializable {
  case system, light, dark

  var title: String {
    switch self {
    case .system: String(localized: "System")
    case .light: String(localized: "Light")
    case .dark: String(localized: "Dark")
    }
  }
}

struct RavenAppearancePalette {
  let surface: Color
  let field: Color
  let section: Color
  let edge: Color
  let text: Color
  let mutedText: Color
  let accent: Color
  let selection: Color
  let frameEdge: Color
  let increasedContrast: Bool
  private let unfocusedSearchEdge: Color
  private let focusedSearchEdge: Color

  init(colorScheme: ColorScheme, contrast: ColorSchemeContrast) {
    self.init(theme: .raven, colorScheme: colorScheme, contrast: contrast)
  }

  init(theme: MaccyTheme, colorScheme: ColorScheme, contrast: ColorSchemeContrast) {
    let increasedContrast = contrast == .increased
    self.increasedContrast = increasedContrast

    guard let tokens = Self.tokens(for: theme, colorScheme: colorScheme) else {
      surface = Color(nsColor: .windowBackgroundColor)
      field = Color(nsColor: .textBackgroundColor)
      section = Color(nsColor: .controlBackgroundColor)
      edge = Color(nsColor: .separatorColor)
      text = Color(nsColor: .labelColor)
      mutedText = Color(nsColor: .secondaryLabelColor)
      accent = .accentColor
      selection = Color(nsColor: .selectedContentBackgroundColor)
      frameEdge = edge
      unfocusedSearchEdge = edge
      focusedSearchEdge = accent
      return
    }

    surface = Self.color(tokens.surface)
    field = Self.color(tokens.field)
    section = Self.color(tokens.section)
    edge = Self.color(tokens.edge)
    text = Self.color(tokens.text)
    mutedText = Self.color(tokens.mutedText)
    accent = Self.color(tokens.accent)
    if increasedContrast {
      selection = Self.color(tokens.selection)
      frameEdge = mutedText
      unfocusedSearchEdge = mutedText
      focusedSearchEdge = accent
    } else {
      selection = Self.color(tokens.selection, over: tokens.surface, amount: 0.65)
      frameEdge = Self.color(tokens.edge, over: tokens.surface, amount: 0.35)
      unfocusedSearchEdge = Self.color(tokens.edge, over: tokens.field, amount: 0.60)
      focusedSearchEdge = Self.color(tokens.accent, over: tokens.field, amount: 0.74)
    }
  }

  var outlineWidth: CGFloat { increasedContrast ? 2 : 1 }
  var selectionRailWidth: CGFloat { increasedContrast ? 3 : 0 }

  func searchOutlineWidth(isFocused: Bool) -> CGFloat {
    if increasedContrast { return isFocused ? 3 : 2 }
    return isFocused ? 1 : 0.5
  }

  func searchOutlineColor(isFocused: Bool) -> Color {
    isFocused ? focusedSearchEdge : unfocusedSearchEdge
  }

  func searchOutline(isFocused: Bool) -> some View {
    RoundedRectangle(cornerRadius: 10, style: .continuous)
      .strokeBorder(searchOutlineColor(isFocused: isFocused), lineWidth: searchOutlineWidth(isFocused: isFocused))
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }

  private struct Tokens {
    let surface, field, section, edge, text, mutedText, accent, selection: UInt32
  }

  // Roles mirror the RavenVoice ReviewThemes preset JSONs; no runtime resource dependency.
  private static func tokens(for theme: MaccyTheme, colorScheme: ColorScheme) -> Tokens? {
    switch (theme, colorScheme) {
    case (.native, _): nil
    case (.raven, .dark):
      Tokens(surface: 0x171923, field: 0x1D2130, section: 0x222636, edge: 0x747B98,
             text: 0xF1EDF9, mutedText: 0xC9C1D9, accent: 0xC6B9FF, selection: 0x443A69)
    case (.raven, _):
      Tokens(surface: 0xF8F6FD, field: 0xFCFAFF, section: 0xEEE9F8, edge: 0x746787,
             text: 0x211933, mutedText: 0x4E415F, accent: 0x593C91, selection: 0xDBCCF6)
    case (.fjord, .dark):
      Tokens(surface: 0x122126, field: 0x18292E, section: 0x1C2C31, edge: 0x779499,
             text: 0xECFAFB, mutedText: 0xBDD9DC, accent: 0x83DDE0, selection: 0x254951)
    case (.fjord, _):
      Tokens(surface: 0xF1F7F7, field: 0xFBFEFE, section: 0xE5EFEF, edge: 0x627D80,
             text: 0x102F35, mutedText: 0x34535A, accent: 0x005E69, selection: 0xC6E6E7)
    case (.paper, .dark):
      Tokens(surface: 0x241F1A, field: 0x2C251F, section: 0x302922, edge: 0x9C8972,
             text: 0xFBF1DF, mutedText: 0xDBCBB4, accent: 0xEFC584, selection: 0x4B3B2A)
    case (.paper, _):
      Tokens(surface: 0xFBF7EF, field: 0xFFFCF6, section: 0xF1EADA, edge: 0x87735A,
             text: 0x35291C, mutedText: 0x584734, accent: 0x815019, selection: 0xEAD8B9)
    case (.ghostTypeCharcoal, _):
      Tokens(surface: 0x2B2F37, field: 0x2F333B, section: 0x31353D, edge: 0x4C515D,
             text: 0xF0EBE2, mutedText: 0xB9ADCA, accent: 0xFFCC88, selection: 0x46404F)
    case (.brownPlum, _):
      Tokens(surface: 0x2C2327, field: 0x372739, section: 0x342B2F, edge: 0x654F69,
             text: 0xEFE3F3, mutedText: 0xB8A9CB, accent: 0xFFBF78, selection: 0x4A2A53)
    }
  }

  private static func color(_ rgb: UInt32, over background: UInt32 = 0, amount: Double = 1) -> Color {
    func channel(_ shift: UInt32) -> Double {
      let foreground = Double((rgb >> shift) & 255)
      let background = Double((background >> shift) & 255)
      return (foreground * amount + background * (1 - amount)) / 255
    }
    return Color(.sRGB, red: channel(16), green: channel(8), blue: channel(0))
  }
}

@propertyWrapper
struct RavenAppearance: DynamicProperty {
  @Default(.maccyTheme) private var selectedTheme
  @Default(.maccyAppearanceMode) private var appearanceMode
  @Default(.useRavenAppearance) private var useRavenAppearance
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.colorSchemeContrast) private var contrast

  var wrappedValue: RavenAppearancePalette? {
    let theme = MaccyTheme.resolve(selectedTheme, useRavenAppearance: useRavenAppearance)
    guard theme != .native else { return nil }
    let effectiveScheme: ColorScheme = switch theme.effectiveMode(appearanceMode) {
    case .system: colorScheme
    case .light: .light
    case .dark: .dark
    }
    return RavenAppearancePalette(theme: theme, colorScheme: effectiveScheme, contrast: contrast)
  }
}

private struct RavenAppearancePaletteKey: EnvironmentKey {
  static let defaultValue: RavenAppearancePalette? = nil
}

extension EnvironmentValues {
  var ravenAppearancePalette: RavenAppearancePalette? {
    get { self[RavenAppearancePaletteKey.self] }
    set { self[RavenAppearancePaletteKey.self] = newValue }
  }
}

struct ContentView: View {
  @RavenAppearance private var ravenPalette
  @State private var appState = AppState.shared
  @State private var modifierFlags = ModifierFlags()
  @State private var scenePhase: ScenePhase = .background
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  @FocusState private var searchFocused: Bool

  var body: some View {
    ZStack {
      if let ravenPalette {
        let shape = RoundedRectangle(cornerRadius: Popup.cornerRadius + Popup.horizontalPadding, style: .continuous)
        shape.fill(ravenPalette.surface)
          .overlay {
            shape.strokeBorder(ravenPalette.frameEdge, lineWidth: ravenPalette.outlineWidth)
          }
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      } else if reduceTransparency {
        RoundedRectangle(cornerRadius: Popup.cornerRadius + Popup.horizontalPadding, style: .continuous)
          .fill(Color(nsColor: .windowBackgroundColor))
          .accessibilityHidden(true)
      } else if #available(macOS 26.0, *) {
        GlassEffectView()
      } else {
        VisualEffectView()
      }

      popupBody
        .frame(maxWidth: .infinity, alignment: .leading)
        .task {
          do {
            try await appState.history.load()
          } catch {
            appState.history.logger.error("Failed to load history: \(error.localizedDescription)")
          }
        }
    }
    .animation(.easeInOut(duration: 0.2), value: appState.searchVisible)
    .environment(appState)
    .environment(modifierFlags)
    .environment(\.ravenAppearancePalette, ravenPalette)
    .environment(\.scenePhase, scenePhase)
    // FloatingPanel is not a scene, so let's implement custom scenePhase..
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) {
      if let window = $0.object as? NSWindow,
         let bundleIdentifier = Bundle.main.bundleIdentifier,
         window.identifier == NSUserInterfaceItemIdentifier(bundleIdentifier) {
        scenePhase = .active
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) {
      if let window = $0.object as? NSWindow,
         let bundleIdentifier = Bundle.main.bundleIdentifier,
         window.identifier == NSUserInterfaceItemIdentifier(bundleIdentifier) {
        scenePhase = .background
      }
    }
  }

  @ViewBuilder
  private var popupBody: some View {
    if let row = appState.editingArchivePin, let archive = appState.history.activeArchiveStore {
      ArchivePinEditor(row: row, store: archive, onClose: { appState.editingArchivePin = nil }) { rows in
        appState.history.refreshArchivePins(rows)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      KeyHandlingView(searchQuery: $appState.history.searchQuery, searchFocused: $searchFocused) {
        VStack(spacing: 0) {
          SlideoutView(controller: appState.preview) {
            HeaderView(
              controller: appState.preview,
              searchFocused: $searchFocused
            )

            VStack(alignment: .leading, spacing: 0) {
              HistoryListView(
                searchQuery: $appState.history.searchQuery,
                searchFocused: $searchFocused
              )

              FooterView(footer: appState.footer)
            }
            .animation(.default.speed(3), value: appState.history.items)
            .animation(
              .default.speed(3),
              value: appState.history.pasteStack?.id
            )
            .padding(.horizontal, Popup.horizontalPadding)
            .onAppear {
              searchFocused = true
            }
            .onMouseMove {
              appState.navigator.isKeyboardNavigating = false
            }
          } slideout: {
            SlideoutContentView()
          }
          .frame(minHeight: 0)
          .layoutPriority(1)
        }
      }
    }
  }
}

extension View {
  func themedForeground(_ color: Color?, fallback: HierarchicalShapeStyle) -> some View {
    foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(fallback))
  }
}

#Preview {
  ContentView()
    .environment(\.locale, .init(identifier: "en"))
    .modelContainer(Storage.shared.container)
}
