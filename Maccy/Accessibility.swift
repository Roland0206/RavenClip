import AppKit

struct Accessibility {
  static var isTrusted: Bool { AXIsProcessTrusted() }

  @MainActor
  static func authorizePaste(
    isTrusted: Bool = Accessibility.isTrusted,
    whenDenied: @MainActor () -> Void = { PasteNotice.accessibilityRequired.show() }
  ) -> Bool {
    guard isTrusted else {
      whenDenied()
      return false
    }
    return true
  }
}

enum PasteNotice {
  case accessibilityRequired
  case targetUnavailable

  @MainActor
  func show() {
    let alert = NSAlert()
    alert.messageText = String(localized: "Copied instead of pasted")
    switch self {
    case .accessibilityRequired:
      alert.informativeText = String(localized: """
        Allow Maccy in System Settings → Privacy & Security → Accessibility to paste automatically. \
        You can still paste manually.
        """)
      alert.addButton(withTitle: String(localized: "Open Accessibility Settings"))
      alert.addButton(withTitle: String(localized: "Not Now"))
    case .targetUnavailable:
      alert.informativeText = String(localized: """
        Maccy couldn’t switch back to your previous app. Switch to it and paste manually.
        """)
      alert.addButton(withTitle: String(localized: "OK"))
    }

    if let window = NSApp.keyWindow, window.attachedSheet == nil {
      alert.beginSheetModal(for: window) { response in
        handleResponse(response)
      }
    } else {
      NSApp.activate()
      handleResponse(alert.runModal())
    }
  }

  @MainActor
  private func handleResponse(_ response: NSApplication.ModalResponse) {
    guard self == .accessibilityRequired, response == .alertFirstButtonReturn,
          let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    else { return }
    NSWorkspace.shared.open(settingsURL)
  }
}
