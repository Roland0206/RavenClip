import Defaults
import KeyboardShortcuts
import Sparkle
import SwiftUI

class AppDelegate: NSObject, NSApplicationDelegate {
  static let jpegHeicCaptureMigrationKey = "2026-08-01-jpeg-heic-capture"
  #if DEBUG
  static let uiTestTogglePopupNotification = Notification.Name("org.p0deje.Maccy.uitests.togglePopup")
  #endif

  var panel: FloatingPanel<ContentView>!

  @objc
  private lazy var statusItem: NSStatusItem = {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    statusItem.behavior = .removalAllowed
    statusItem.button?.action = #selector(performStatusItemClick)
    statusItem.button?.image = Defaults[.menuIcon].image
    statusItem.button?.imagePosition = .imageLeft
    statusItem.button?.target = self
    return statusItem
  }()

  private var isStatusItemDisabled: Bool {
    Defaults[.ignoreEvents] || Defaults[.enabledPasteboardTypes].isEmpty
  }

  private var statusItemVisibilityObserver: NSKeyValueObservation?
  private var isSystemTerminating = false

  deinit {
    NSWorkspace.shared.notificationCenter.removeObserver(self)
    DistributedNotificationCenter.default().removeObserver(self)
  }

  func applicationWillFinishLaunching(_ notification: Notification) { // swiftlint:disable:this function_body_length
    #if DEBUG
    if TestingEnvironment.isEnabled {
      UserDefaults.standard.removePersistentDomain(forName: Defaults.Keys.testingSuiteName)
      UIPerformanceProbe.shared?.startObserving()
      DistributedNotificationCenter.default().addObserver(
        self,
        selector: #selector(togglePopupForUITesting),
        name: Self.uiTestTogglePopupNotification,
        object: nil
      )
      SPUUpdater(hostBundle: Bundle.main,
                 applicationBundle: Bundle.main,
                 userDriver: SPUStandardUserDriver(hostBundle: Bundle.main, delegate: nil),
                 delegate: nil)
      .automaticallyChecksForUpdates = false
    }
    #endif

    // Bridge FloatingPanel via AppDelegate.
    AppState.shared.appDelegate = self

    NSWorkspace.shared.notificationCenter.addObserver(
      self,
      selector: #selector(workspaceWillPowerOff),
      name: NSWorkspace.willPowerOffNotification,
      object: nil
    )

    Clipboard.shared.onNewCopy { History.shared.add($0) }
    Clipboard.shared.start()

    Task {
      for await _ in Defaults.updates(.clipboardCheckInterval, initial: false) {
        Clipboard.shared.restart()
      }
    }

    statusItemVisibilityObserver = observe(\.statusItem.isVisible, options: .new) { _, change in
      if let newValue = change.newValue, Defaults[.showInStatusBar] != newValue {
        Defaults[.showInStatusBar] = newValue
      }
    }

    Task {
      for await value in Defaults.updates(.showInStatusBar) {
        statusItem.isVisible = value
      }
    }

    Task {
      for await value in Defaults.updates(.menuIcon, initial: false) {
        statusItem.button?.image = value.image
      }
    }

    synchronizeMenuIconText()
    Task {
      for await value in Defaults.updates(.showRecentCopyInMenuBar) {
        if value {
          statusItem.button?.title = AppState.shared.menuIconText
        } else {
          statusItem.button?.title = ""
        }
      }
    }

    Task {
      for await _ in Defaults.updates(.ignoreEvents) {
        statusItem.button?.appearsDisabled = isStatusItemDisabled
      }
    }

    Task {
      for await _ in Defaults.updates(.enabledPasteboardTypes) {
        statusItem.button?.appearsDisabled = isStatusItemDisabled
      }
    }
  }

  func applicationDidFinishLaunching(_ aNotification: Notification) {
    #if DEBUG
    if !TestingEnvironment.isEnabled {
      migrateUserDefaults()
    }
    #else
    migrateUserDefaults()
    #endif
    disableUnusedGlobalHotkeys()

    ScreenshotShelf.shared.restore()
    Task {
      for await _ in Defaults.updates(.ignoreEvents, initial: false) {
        ScreenshotShelf.shared.capturePauseChanged()
      }
    }

    panel = FloatingPanel(
      contentRect: NSRect(origin: .zero, size: Defaults[.windowSize]),
      identifier: Bundle.main.bundleIdentifier ?? "org.p0deje.Maccy",
      statusBarButton: statusItem.button,
      onClose: { AppState.shared.popup.reset() }
    ) {
      ContentView()
    }
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    panel.toggle(height: AppState.shared.popup.height)
    return true
  }

  func applicationWillTerminate(_ notification: Notification) {
    if shouldClearHistoryOnTerminate {
      AppState.shared.history.clear()
    }
  }

  var shouldClearHistoryOnTerminate: Bool {
    Defaults[.clearOnQuit] && !isSystemTerminating
  }

  @objc
  func workspaceWillPowerOff(_ notification: Notification) {
    isSystemTerminating = true
  }

  func migrateUserDefaults() {
    if Defaults[.migrations]["2024-07-01-version-2"] != true {
      // Start 2.x from scratch.
      Defaults.reset(.migrations)

      // Inverse hide* configuration keys.
      Defaults[.showFooter] = !UserDefaults.standard.bool(forKey: "hideFooter")
      Defaults[.showSearch] = !UserDefaults.standard.bool(forKey: "hideSearch")
      Defaults[.showTitle] = !UserDefaults.standard.bool(forKey: "hideTitle")
      UserDefaults.standard.removeObject(forKey: "hideFooter")
      UserDefaults.standard.removeObject(forKey: "hideSearch")
      UserDefaults.standard.removeObject(forKey: "hideTitle")

      Defaults[.migrations]["2024-07-01-version-2"] = true
    }

    if Defaults[.migrations]["2026-07-12-preview-delay-200"] != true {
      if Defaults[.previewDelay] == 1500 {
        Defaults[.previewDelay] = 200
      }
      Defaults[.migrations]["2026-07-12-preview-delay-200"] = true
    }

    if Defaults[.migrations][Self.jpegHeicCaptureMigrationKey] != true {
      if !Defaults[.enabledPasteboardTypes].isDisjoint(with: StorageType.images.types) {
        Defaults[.enabledPasteboardTypes].formUnion(StorageType.images.types)
      }
      Defaults[.migrations][Self.jpegHeicCaptureMigrationKey] = true
    }

    // The following defaults are not used in Maccy 2.x
    // and should be removed in 3.x.
    // - LaunchAtLogin__hasMigrated
    // - avoidTakingFocus
    // - saratovSeparator
    // - maxMenuItemLength
    // - maxMenuItems
  }

  #if DEBUG
  @objc
  private func togglePopupForUITesting() {
    DispatchQueue.main.async {
      NSApp.activate(ignoringOtherApps: true)
      self.panel?.toggle(height: AppState.shared.popup.height)
    }
  }
  #endif

  @objc
  private func performStatusItemClick() {
    if let event = NSApp.currentEvent {
      let modifierFlags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

      if modifierFlags.contains(.option) {
        Defaults[.ignoreEvents].toggle()

        if modifierFlags.contains(.shift) {
          Defaults[.ignoreOnlyNextEvent] = Defaults[.ignoreEvents]
        }

        return
      }
    }

    panel.toggle(height: AppState.shared.popup.height, at: .statusItem)
  }

  private func synchronizeMenuIconText() {
    _ = withObservationTracking {
      AppState.shared.menuIconText
    } onChange: {
      DispatchQueue.main.async {
        if Defaults[.showRecentCopyInMenuBar] {
          self.statusItem.button?.title = AppState.shared.menuIconText
        }
        self.synchronizeMenuIconText()
      }
    }
  }

  private func disableUnusedGlobalHotkeys() {
    let names: [KeyboardShortcuts.Name] = [.delete, .pin, .togglePreview]
    KeyboardShortcuts.disable(names)

    NotificationCenter.default.addObserver(
      forName: Notification.Name("KeyboardShortcuts_shortcutByNameDidChange"),
      object: nil,
      queue: nil
    ) { notification in
      if let name = notification.userInfo?["name"] as? KeyboardShortcuts.Name, names.contains(name) {
        KeyboardShortcuts.disable(name)
      }
    }
  }
}

#if DEBUG
enum TestingEnvironment {
  static let isEnabled = CommandLine.arguments.contains("enable-testing")
  static let coordinatedRunDirectory: URL? = {
    guard isEnabled, let token = ProcessInfo.processInfo.environment["MACCY_UI_PERFORMANCE_RUN_ID"],
          let runID = UUID(uuidString: token) else { return nil }
    return FileManager.default.temporaryDirectory.appending(path: "MaccyPerf-\(runID.uuidString)")
  }()
  static let runDirectory = coordinatedRunDirectory ?? FileManager.default.temporaryDirectory
    .appending(path: "MaccyTests-\(UUID().uuidString)")
  static let pasteboardName: String = {
    let token = ProcessInfo.processInfo.environment["MACCY_TEST_PASTEBOARD_TOKEN"].flatMap(UUID.init(uuidString:))
    return "org.p0deje.Maccy.uitests.\((token ?? UUID()).uuidString)"
  }()
}

private struct UIPerformanceSnapshot: Encodable {
  let requestID: String
  let processID: pid_t
  let archivePayloadBytes: Int
  let capturePayloadBytes: Int
  let baselineResidentBytes: UInt64
  let sampledPeakResidentBytes: UInt64
  let residentSamples: Int
}

final class UIPerformanceProbe: NSObject {
  static let shared = TestingEnvironment.coordinatedRunDirectory.map { UIPerformanceProbe(directory: $0) }
  private static let notification = Notification.Name("org.p0deje.Maccy.uitests.performanceProbe")

  private let directory: URL
  private let lock = NSLock()
  private let samplingQueue = DispatchQueue(label: "org.p0deje.Maccy.uitests.residentSampler", qos: .userInitiated)
  private var timer: DispatchSourceTimer?
  private var archivePayloadBytes = 0
  private var capturePayloadBytes = 0
  private var baselineResidentBytes: UInt64 = 0
  private var sampledPeakResidentBytes: UInt64 = 0
  private var residentSamples = 0

  private init(directory: URL) {
    self.directory = directory
  }

  func startObserving() {
    DistributedNotificationCenter.default().addObserver(
      self, selector: #selector(handleRequest(_:)), name: Self.notification, object: directory.lastPathComponent,
      suspensionBehavior: .deliverImmediately
    )
  }

  func recordArchiveBytes(_ count: Int) {
    guard count > 0 else { return }
    lock.lock()
    if timer != nil { archivePayloadBytes += count }
    lock.unlock()
  }

  func recordCaptureBytes(_ count: Int) {
    lock.lock()
    if timer != nil { capturePayloadBytes += count }
    lock.unlock()
  }

  @objc private func handleRequest(_ notification: Notification) {
    guard let requestID = notification.userInfo?["id"] as? String,
          let begin = notification.userInfo?["begin"] as? Bool else { return }

    lock.lock()
    if begin && timer == nil {
      archivePayloadBytes = 0
      capturePayloadBytes = 0
      baselineResidentBytes = Self.residentBytes() ?? 0
      sampledPeakResidentBytes = baselineResidentBytes
      residentSamples = baselineResidentBytes > 0 ? 1 : 0
      let timer = DispatchSource.makeTimerSource(queue: samplingQueue)
      timer.schedule(deadline: .now() + .milliseconds(5), repeating: .milliseconds(5), leeway: .milliseconds(1))
      timer.setEventHandler { [weak self] in self?.sampleResidentMemory() }
      self.timer = timer
      timer.resume()
    } else if !begin && timer != nil {
      sampleResidentMemoryLocked()
      timer?.cancel()
      timer = nil
    } else {
      lock.unlock()
      return
    }

    let snapshot = UIPerformanceSnapshot(
      requestID: requestID, processID: getpid(), archivePayloadBytes: archivePayloadBytes,
      capturePayloadBytes: capturePayloadBytes,
      baselineResidentBytes: baselineResidentBytes, sampledPeakResidentBytes: sampledPeakResidentBytes,
      residentSamples: residentSamples
    )
    lock.unlock()

    if let data = try? JSONEncoder().encode(snapshot) {
      try? data.write(to: directory.appending(path: "snapshot.json"), options: .atomic)
    }
  }

  private func sampleResidentMemory() {
    lock.lock()
    if timer != nil { sampleResidentMemoryLocked() }
    lock.unlock()
  }

  private func sampleResidentMemoryLocked() {
    guard let bytes = Self.residentBytes() else { return }
    sampledPeakResidentBytes = max(sampledPeakResidentBytes, bytes)
    residentSamples += 1
  }

  private static func residentBytes() -> UInt64? {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.stride / MemoryLayout<integer_t>.stride)
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
      }
    }
    return result == KERN_SUCCESS ? info.resident_size : nil
  }
}
#endif
