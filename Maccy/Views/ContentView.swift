import Defaults
import SwiftData
import SwiftUI

struct RavenAppearancePalette {
  let surface: Color
  let field: Color
  let edge: Color
  let text: Color
  let accent: Color
  let selection: Color
  let increasedContrast: Bool

  init(colorScheme: ColorScheme, contrast: ColorSchemeContrast) {
    let increasedContrast = contrast == .increased
    self.increasedContrast = increasedContrast

    // Standard roles mirror RavenVoice's raven / raven-light presets; preferences stay local.
    switch colorScheme {
    case .dark:
      surface = Self.color(0x171923)
      field = Self.color(0x1D2130)
      edge = Self.color(increasedContrast ? 0xC9C1D9 : 0x747B98)
      text = Self.color(increasedContrast ? 0xFFFFFF : 0xF1EDF9)
      accent = Self.color(increasedContrast ? 0xDFD6FF : 0xC6B9FF)
      selection = Self.color(0x443A69)
    default:
      surface = Self.color(0xF8F6FD)
      field = Self.color(0xFCFAFF)
      edge = Self.color(increasedContrast ? 0x4E415F : 0x746787)
      text = Self.color(increasedContrast ? 0x110B1D : 0x211933)
      accent = Self.color(increasedContrast ? 0x3D216C : 0x593C91)
      selection = Self.color(0xDBCCF6)
    }
  }

  var outlineWidth: CGFloat { increasedContrast ? 2 : 1 }
  var selectionRailWidth: CGFloat { increasedContrast ? 3 : 2 }

  func searchOutlineWidth(isFocused: Bool) -> CGFloat {
    outlineWidth + (isFocused ? 1 : 0)
  }

  func searchOutline(isFocused: Bool) -> some View {
    RoundedRectangle(cornerRadius: 10, style: .continuous)
      .strokeBorder(isFocused ? accent : edge, lineWidth: searchOutlineWidth(isFocused: isFocused))
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }

  private static func color(_ rgb: UInt32) -> Color {
    Color(
      .sRGB, red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
      blue: Double(rgb & 255) / 255
    )
  }
}

@propertyWrapper
struct RavenAppearance: DynamicProperty {
  @Default(.useRavenAppearance) private var isEnabled
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.colorSchemeContrast) private var contrast

  var wrappedValue: RavenAppearancePalette? {
    isEnabled ? RavenAppearancePalette(colorScheme: colorScheme, contrast: contrast) : nil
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

  @FocusState private var searchFocused: Bool

  var body: some View {
    ZStack {
      if let ravenPalette {
        let shape = RoundedRectangle(cornerRadius: Popup.cornerRadius + Popup.horizontalPadding, style: .continuous)
        shape.fill(ravenPalette.surface)
          .overlay {
            shape.strokeBorder(ravenPalette.edge, lineWidth: ravenPalette.outlineWidth)
          }
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      } else if #available(macOS 26.0, *) {
        GlassEffectView()
      } else {
        VisualEffectView()
      }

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
}

#Preview {
  ContentView()
    .environment(\.locale, .init(identifier: "en"))
    .modelContainer(Storage.shared.container)
}
