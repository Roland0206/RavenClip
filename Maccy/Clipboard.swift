import AppKit
import Defaults
import Sauce

class Clipboard {
  static let shared = Clipboard()

  static var defaultPasteboard: NSPasteboard {
    #if DEBUG
    if TestingEnvironment.isEnabled {
      return NSPasteboard(name: .init(TestingEnvironment.pasteboardName))
    }
    #endif
    return .general
  }

  typealias OnNewCopyHook = (HistoryItem) -> Void

  private var onNewCopyHooks: [OnNewCopyHook] = []
  var changeCount: Int

  private let pasteboard: NSPasteboard
  private var pendingPopupRefresh: (changeCount: Int, sourceBundleIdentifier: String?)?

  private var timer: Timer?

  private let dynamicTypePrefix = "dyn."
  private let microsoftSourcePrefix = "com.microsoft.ole.source."
  private let supportedTypes: Set<NSPasteboard.PasteboardType> = [
    .fileURL,
    .heic,
    .html,
    .jpeg,
    .png,
    .rtf,
    .string,
    .tiff
  ]
  private let ignoredTypes = NSPasteboard.PasteboardType.privacyMarkerTypes
  private let unpersistableTypes: Set<NSPasteboard.PasteboardType> = [
    .source,
    .appleWebArchive,
    .safariWebArchve
  ]

  private var enabledTypes: Set<NSPasteboard.PasteboardType> { Defaults[.enabledPasteboardTypes] }
  private var disabledTypes: Set<NSPasteboard.PasteboardType> { supportedTypes.subtracting(enabledTypes) }

  private let frontmostApplication: () -> NSRunningApplication?
  private var sourceApp: NSRunningApplication? { frontmostApplication() }

  init(
    pasteboard: NSPasteboard = Clipboard.defaultPasteboard,
    frontmostApplication: @escaping () -> NSRunningApplication? = { NSWorkspace.shared.frontmostApplication }
  ) {
    self.pasteboard = pasteboard
    self.frontmostApplication = frontmostApplication
    changeCount = pasteboard.changeCount
  }

  func isPersistable(_ type: NSPasteboard.PasteboardType) -> Bool {
    !unpersistableTypes.contains(type) &&
      !type.rawValue.hasPrefix(microsoftSourcePrefix) &&
      !type.rawValue.hasPrefix(dynamicTypePrefix)
  }

  func onNewCopy(_ hook: @escaping OnNewCopyHook) {
    onNewCopyHooks.append(hook)
  }

  func clearHooks() {
    onNewCopyHooks = []
  }

  func start() {
    timer = Timer.scheduledTimer(
      timeInterval: Defaults[.clipboardCheckInterval],
      target: self,
      selector: #selector(checkForChangesInPasteboard),
      userInfo: nil,
      repeats: true
    )
  }

  func restart() {
    timer?.invalidate()
    start()
  }

  @MainActor
  func copyInMaccy(_ string: String) {
    pasteboard.clearContents()
    pasteboard.setString(string, forType: .string)
    pasteboard.setString("", forType: .fromMaccy)
    pasteboard.setString(NSPasteboard.PasteboardType.fromMaccy.rawValue, forType: .source)
    sync()
    checkForChangesInPasteboard()
  }

  @MainActor
  func copy(_ item: HistoryItem?, removeFormatting: Bool = false) {
    guard let item else { return }

    pasteboard.clearContents()
    var contents = item.contents

    if removeFormatting {
      contents = clearFormatting(contents)
    }

    for content in contents {
      guard content.type != NSPasteboard.PasteboardType.fileURL.rawValue else { continue }
      pasteboard.setData(content.value, forType: NSPasteboard.PasteboardType(content.type))
    }

    // Use writeObjects for file URLs so that multiple files that are copied actually work.
    // Only do this for file URLs because it causes an issue with some other data types (like formatted text)
    // where the item is pasted more than once.
    let fileURLItems: [NSPasteboardItem] = contents.compactMap { item in
      guard item.type == NSPasteboard.PasteboardType.fileURL.rawValue else { return nil }
      guard let value = item.value else { return nil }
      let pasteItem = NSPasteboardItem()
      pasteItem.setData(value, forType: NSPasteboard.PasteboardType(item.type))
      return pasteItem
    }
    pasteboard.writeObjects(fileURLItems)

    pasteboard.setString("", forType: .fromMaccy)
    pasteboard.setString(item.application ?? "", forType: .source)
    sync()

    Task {
      Notifier.notify(body: item.title, sound: .knock)
      checkForChangesInPasteboard()
    }
  }

  @MainActor
  func copyShelfScreenshot(_ data: Data, type: NSPasteboard.PasteboardType) -> Bool {
    let item = NSPasteboardItem()
    guard item.setData(data, forType: type),
          item.setString("", forType: .transient),
          item.setString("", forType: .fromMaccy),
          item.setString(NSPasteboard.PasteboardType.fromMaccy.rawValue, forType: .source) else { return false }
    pasteboard.clearContents()
    return pasteboard.writeObjects([item])
  }

  @MainActor
  func paste() {
    guard Accessibility.authorizePaste() else { return }
    postPasteKeys()
  }

  @MainActor
  func paste(to target: NSRunningApplication?) async {
    guard Accessibility.authorizePaste() else { return }
    guard let target, target.processIdentifier != ProcessInfo.processInfo.processIdentifier,
          await restorePasteFocus(to: target) else {
      if !Task.isCancelled { PasteNotice.targetUnavailable.show() }
      return
    }
    guard !Task.isCancelled, !target.isTerminated else { return }
    postPasteKeys(targetPID: target.processIdentifier)
  }

  @MainActor
  private func restorePasteFocus(to target: NSRunningApplication) async -> Bool {
    guard !Task.isCancelled, !target.isTerminated else { return false }
    let targetPID = target.processIdentifier
    if sourceApp?.processIdentifier == targetPID { return true }
    // Let the background target accept activation before sending keys.
    NSApp.yieldActivation(to: target)
    guard target.activate(options: []) else { return false }
    for _ in 0..<20 {
      if sourceApp?.processIdentifier == targetPID { return true }
      do {
        try await Task.sleep(for: .milliseconds(25))
      } catch {
        return false
      }
    }
    return sourceApp?.processIdentifier == targetPID
  }

  // Based on https://github.com/Clipy/Clipy/blob/develop/Clipy/Sources/Services/PasteService.swift.
  private func postPasteKeys(targetPID: pid_t? = nil) {
    // Add flag that left/right modifier key has been pressed.
    // See https://github.com/TermiT/Flycut/pull/18 for details.
    let cmdFlag = CGEventFlags(rawValue: UInt64(KeyChord.pasteKeyModifiers.rawValue) | 0x000008)
    var vCode = Sauce.shared.keyCode(for: KeyChord.pasteKey)

    // Force QWERTY keycode when keyboard layout switches to
    // QWERTY upon pressing ⌘ key (e.g. "Dvorak - QWERTY ⌘").
    // See https://github.com/p0deje/Maccy/issues/482 for details.
    if KeyboardLayout.current.commandSwitchesToQWERTY && cmdFlag.contains(.maskCommand) {
      vCode = KeyChord.pasteKey.QWERTYKeyCode
    }

    let source = CGEventSource(stateID: .combinedSessionState)
    // Disable local keyboard events while pasting
    source?.setLocalEventsFilterDuringSuppressionState([.permitLocalMouseEvents, .permitSystemDefinedEvents],
                                                       state: .eventSuppressionStateSuppressionInterval)

    let keyVDown = CGEvent(keyboardEventSource: source, virtualKey: vCode, keyDown: true)
    let keyVUp = CGEvent(keyboardEventSource: source, virtualKey: vCode, keyDown: false)
    keyVDown?.flags = cmdFlag
    keyVUp?.flags = cmdFlag
    if let targetPID {
      keyVDown?.postToPid(targetPID)
      keyVUp?.postToPid(targetPID)
    } else {
      keyVDown?.post(tap: .cgSessionEventTap)
      keyVUp?.post(tap: .cgSessionEventTap)
    }
  }

  func clear() {
    guard Defaults[.clearSystemClipboard] else {
      return
    }

    pasteboard.clearContents()
  }

  @MainActor
  func preparePopupRefresh() -> Int? {
    let generation = pasteboard.changeCount
    guard generation != changeCount else { return nil }

    // The timer may consume this generation before the queued refresh does.
    if pendingPopupRefresh?.changeCount != generation {
      pendingPopupRefresh = (generation, sourceApp?.bundleIdentifier)
    }
    return generation
  }

  @MainActor
  func refreshAfterPopupOpen(changeCount generation: Int) {
    guard pendingPopupRefresh?.changeCount == generation else { return }
    capturePasteboardChanges(expectedChangeCount: generation)
  }

  @objc
  @MainActor
  func checkForChangesInPasteboard() {
    capturePasteboardChanges()
  }

  @MainActor
  private func capturePasteboardChanges(expectedChangeCount: Int? = nil) {
    let generation = pasteboard.changeCount
    let popupRefresh = pendingPopupRefresh
    pendingPopupRefresh = nil
    guard generation != changeCount,
          expectedChangeCount == nil || generation == expectedChangeCount else { return }

    let usesPopupSource = popupRefresh?.changeCount == generation
    changeCount = generation

    if shouldSkipCurrentCopy() {
      return
    }

    if consumeIgnoredEvent() {
      return
    }

    // Reading types on NSPasteboard gives all the available
    // types - even the ones that are not present on the NSPasteboardItem.
    // See https://github.com/p0deje/Maccy/issues/241.
    if shouldIgnore(Set(pasteboard.types ?? [])) {
      return
    }

    let destination = usesPopupSource ? popupRefresh?.sourceBundleIdentifier : sourceApp?.bundleIdentifier
    if let destination, shouldIgnore(destination) { return }
    if destination == nil && Defaults[.ignoreAllAppsExceptListed] { return }

    let items = pasteboard.pasteboardItems ?? []
    let hints = items.compactMap(Self.sourceHint)
    // Hints may veto capture, never authorize it. Check each even if the merged item has no single writer.
    if hints.contains(where: shouldIgnore) { return }
    let writer = hints.count == items.count && hints.allSatisfy({ $0 == hints.first }) ? hints.first : nil
    let isReplay = items.contains { $0.types.contains(.fromMaccy) }

    // Some applications (BBEdit, Edge) add 2 items to pasteboard when copying
    // so it's better to merge all data into a single record.
    // - https://github.com/p0deje/Maccy/issues/78
    // - https://github.com/p0deje/Maccy/issues/472
    var contents = [HistoryItemContent]()
    items.forEach({ item in
      var types = Set(item.types)
      if types.contains(.string) && isEmptyString(item) && !richText(item) {
        return
      }

      if shouldIgnore(item) {
        return
      }

      types = types
        .subtracting(disabledTypes)
        .filter(isPersistable)

      // Avoid reading Microsoft Word links from bookmarks and cross-references.
      // https://github.com/p0deje/Maccy/issues/613
      // https://github.com/p0deje/Maccy/issues/770
      if types.isSuperset(of: [.microsoftLinkSource, .microsoftObjectLink]) {
        types = types.subtracting([.microsoftLinkSource, .microsoftObjectLink, .pdf])
      }

      types.forEach { type in
        let data = item.data(forType: type)
        #if DEBUG
        UIPerformanceProbe.shared?.recordCaptureBytes(data?.count ?? 0)
        #endif
        contents.append(HistoryItemContent(type: type.rawValue, value: data))
      }
    })

    guard !contents.isEmpty,
          !usesPopupSource || pasteboard.changeCount == generation else { return }

    let historyItem = HistoryItem(contents: contents)

    if #unavailable(macOS 15.0) {
      // On macOS 14 the history item needs to be inserted into storage directly after creating it.
      try? History.shared.insertIntoStorage(historyItem)
    }

    historyItem.application = isReplay ? destination : (writer ?? destination)
    historyItem.title = historyItem.generateTitle()

    onNewCopyHooks.forEach({ $0(historyItem) })
  }

  private func shouldSkipCurrentCopy() -> Bool {
    let copiedFromMaccy = pasteboard.pasteboardItems?.contains(where: {
      $0.types.contains(.fromMaccy)
    }) == true
    if !copiedFromMaccy {
      // External copy occurred. Stop the current paste stack.
      // Maybe queue it into the paste stack? Configurable behaviour?
      AppState.shared.history.interruptPasteStack()
    }

    return copiedFromMaccy &&
      pasteboard.string(forType: .source) == NSPasteboard.PasteboardType.fromMaccy.rawValue
  }

  private func consumeIgnoredEvent() -> Bool {
    guard Defaults[.ignoreEvents] else { return false }

    if Defaults[.ignoreOnlyNextEvent] {
      Defaults[.ignoreEvents] = false
      Defaults[.ignoreOnlyNextEvent] = false
    }
    return true
  }

  private func shouldIgnore(_ types: Set<NSPasteboard.PasteboardType>) -> Bool {
    let ignoredTypes = self.ignoredTypes
      .union(Defaults[.ignoredPasteboardTypes].map({ NSPasteboard.PasteboardType($0) }))

    return types.isDisjoint(with: enabledTypes) ||
      !types.isDisjoint(with: ignoredTypes)
  }

  private static func sourceHint(_ item: NSPasteboardItem) -> String? {
    guard item.types.contains(.source), let value = item.string(forType: .source),
          value.utf8.count <= 255, value.contains(".") else { return nil }
    let components = value.utf8.split(separator: 46, omittingEmptySubsequences: false)
    guard components.allSatisfy({ part in
      !part.isEmpty && part.allSatisfy { (65...90).contains($0) || (97...122).contains($0) ||
        (48...57).contains($0) || $0 == 45 }
    }) else { return nil }
    return value
  }

  private func shouldIgnore(_ sourceAppBundle: String) -> Bool {
    if Defaults[.ignoreAllAppsExceptListed] {
      return !Defaults[.ignoredApps].contains(sourceAppBundle)
    } else {
      return Defaults[.ignoredApps].contains(sourceAppBundle)
    }
  }

  private func shouldIgnore(_ item: NSPasteboardItem) -> Bool {
    guard let string = item.string(forType: .string) else { return false }
    return IgnoredRegexps.shared.matches(string)
  }

  private func isEmptyString(_ item: NSPasteboardItem) -> Bool {
    guard let string = item.string(forType: .string) else {
      return true
    }

    return string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private func richText(_ item: NSPasteboardItem) -> Bool {
    if let rtf = item.data(forType: .rtf) {
      if let attributedString = NSAttributedString(rtf: rtf, documentAttributes: nil) {
        return !attributedString.string.isEmpty
      }
    }

    if let html = item.data(forType: .html) {
      if let attributedString = NSAttributedString(html: html, documentAttributes: nil) {
        return !attributedString.string.isEmpty
      }
    }

    return false
  }

  // Some applications requires window be unfocused and focused back to sync the clipboard.
  // - Chrome Remote Desktop (https://github.com/p0deje/Maccy/issues/948)
  // - Netbeans (https://github.com/p0deje/Maccy/issues/879)
  private func sync() {
    guard let app = sourceApp,
          app.bundleURL?.lastPathComponent == "Chrome Remote Desktop.app" ||
            app.localizedName?.contains("NetBeans") == true else {
      return
    }

    NSApp.activate(ignoringOtherApps: true)
    NSApp.hide(self)
  }

  private func clearFormatting(_ contents: [HistoryItemContent]) -> [HistoryItemContent] {
    var newContents: [HistoryItemContent] = contents
    let stringContents = contents.filter { NSPasteboard.PasteboardType($0.type) == .string }

    // If there is no string representation of data,
    // behave like we didn't have to remove formatting.
    if !stringContents.isEmpty {
      newContents = stringContents

      // Preserve file URLs.
      // https://github.com/p0deje/Maccy/issues/962
      let fileURLContents = contents.filter { NSPasteboard.PasteboardType($0.type) == .fileURL }
      if !fileURLContents.isEmpty {
        newContents += fileURLContents
      }
    }

    return newContents
  }
}

final class IgnoredRegexps {
  static let shared = IgnoredRegexps()

  enum ValidationError: Error, Equatable {
    case empty
    case invalidSyntax
  }

  private let lock = NSLock()
  private var patterns: [String] = []
  private var expressions: [NSRegularExpression] = []
  private var invalidPatterns: Set<String> = []

  private init() {}

  static func validationError(for pattern: String) -> ValidationError? {
    if case .failure(let error) = compile(pattern) { return error }
    return nil
  }

  func matches(_ string: String) -> Bool {
    let expressions = snapshot().expressions
    let range = NSRange(string.startIndex..., in: string)
    return expressions.contains { $0.firstMatch(in: string, range: range) != nil }
  }

  var invalidSavedPatterns: Set<String> { snapshot().invalidPatterns }

  private func snapshot() -> (expressions: [NSRegularExpression], invalidPatterns: Set<String>) {
    lock.withLock {
      let currentPatterns = Defaults[.ignoreRegexp]
      if currentPatterns != patterns {
        patterns = currentPatterns
        expressions.removeAll()
        invalidPatterns.removeAll()
        for pattern in patterns {
          switch Self.compile(pattern) {
          case .success(let expression): expressions.append(expression)
          case .failure: invalidPatterns.insert(pattern)
          }
        }
      }
      return (expressions, invalidPatterns)
    }
  }

  private static func compile(_ pattern: String) -> Result<NSRegularExpression, ValidationError> {
    guard !pattern.isEmpty else { return .failure(.empty) }
    guard let expression = try? NSRegularExpression(pattern: pattern) else { return .failure(.invalidSyntax) }
    return .success(expression)
  }
}
