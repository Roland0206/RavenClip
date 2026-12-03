import AppKit
import Combine
import Defaults

extension NSApplication {
  var alertWindow: NSWindow? { windows.first { $0.className == "_NSAlertPanel" } }
  var characterPickerWindow: NSWindow? { windows.first { $0.className == "NSPanelViewBridge" } }
}

/// Restrict overrides to content windows; menus, system panels and other apps inherit macOS normally.
@MainActor
final class ThemeWindows {
  static let shared = ThemeWindows()
  private let windows = NSHashTable<NSWindow>.weakObjects()
  private var changes: AnyCancellable?

  private init() {
    let display = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
      .map { _ in () }
    changes = Defaults.publisher(keys: .maccyTheme, .maccyAppearanceMode, .useRavenAppearance, options: [])
      .merge(with: display)
      .receive(on: DispatchQueue.main)
      .sink { [weak self] in self?.refresh() }
  }

  func track(_ window: NSWindow) {
    windows.add(window)
    apply(to: window)
  }

  private func refresh() {
    for window in windows.allObjects { apply(to: window) }
  }

  static func name(theme: MaccyTheme, mode: MaccyAppearanceMode, highContrast: Bool) -> NSAppearance.Name? {
    switch theme.effectiveMode(mode) {
    case .system: return nil
    case .light: return highContrast ? .accessibilityHighContrastAqua : .aqua
    case .dark: return highContrast ? .accessibilityHighContrastDarkAqua : .darkAqua
    }
  }

  private func apply(to window: NSWindow) {
    let name = Self.name(theme: .current, mode: Defaults[.maccyAppearanceMode],
                         highContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
    // nil means inherit live system changes, not merely snapshot the current light/dark setting.
    if window.appearance?.name != name { window.appearance = name.flatMap(NSAppearance.init(named:)) }
  }
}
