import KeyboardShortcuts

extension KeyboardShortcuts.Name {
  private static func preferenceName(_ name: String) -> String {
    #if DEBUG
    if TestingEnvironment.isEnabled { return "\(name)-uitests" }
    #endif
    return name
  }

  static let popup: Self = {
    #if DEBUG
    if TestingEnvironment.isEnabled {
      return Self(preferenceName("popup"), default: Shortcut(.f18, modifiers: [.command, .shift]))
    }
    #endif
    return Self("popup", default: Shortcut(.c, modifiers: [.command, .shift]))
  }()
  static let pin = Self(preferenceName("pin"), default: Shortcut(.p, modifiers: [.option]))
  static let delete = Self(preferenceName("delete"), default: Shortcut(.delete, modifiers: [.option]))
  static let togglePreview = Self(preferenceName("togglePreview"), default: Shortcut(.space, modifiers: [.control]))
}
