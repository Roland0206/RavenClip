import Defaults
import SwiftUI

class ApplicationImage {
  typealias ApplicationURLProvider = (String) -> URL?
  typealias IconProvider = (URL) -> NSImage
  typealias WatcherFactory = (
    URL,
    DispatchSource.FileSystemEvent,
    @escaping (DispatchSource.FileSystemEvent) -> Void
  ) -> (() -> Void)?

  fileprivate static let fallbackImage = NSImage(
    systemSymbolName: "questionmark.app.dashed",
    accessibilityDescription: nil
  )!
  private static let retryInterval: TimeInterval = 60 * 60

  let bundleIdentifier: String?
  private let applicationURLProvider: ApplicationURLProvider
  private let iconProvider: IconProvider
  private let watcherFactory: WatcherFactory
  private var image: NSImage?
  private var lastChecked: Date?
  private var cancelWatcher: (() -> Void)?
  private var watcherIdentifier = 0

  init(
    bundleIdentifier: String?,
    image: NSImage? = nil,
    applicationURLProvider: @escaping ApplicationURLProvider = {
      NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
    },
    iconProvider: @escaping IconProvider = {
      NSWorkspace.shared.icon(forFile: $0.path)
    },
    watcherFactory: @escaping WatcherFactory = ApplicationImage.makeWatcher
  ) {
    self.bundleIdentifier = bundleIdentifier
    self.image = image
    self.applicationURLProvider = applicationURLProvider
    self.iconProvider = iconProvider
    self.watcherFactory = watcherFactory
  }

  deinit {
    stopWatching()
  }

  var nsImage: NSImage {
    guard let bundleIdentifier else {
      return Self.fallbackImage
    }

    if let image {
      return image
    }

    // The image has been queried before but since the application has been deleted.
    // Check from time to time if the application has returned.
    if let lastChecked,
      Date().timeIntervalSince(lastChecked) < Self.retryInterval {
      return Self.fallbackImage
    }
    lastChecked = .now

    if let appURL = applicationURLProvider(bundleIdentifier) {
      let img = iconProvider(appURL)
      image = img
      startWatching(appURL)
      return img
    }

    return Self.fallbackImage
  }

  private func startWatching(_ appURL: URL) {
    stopWatching()
    let identifier = watcherIdentifier
    cancelWatcher = watcherFactory(
      appURL,
      [.write, .delete, .rename, .revoke]
    ) { [weak self] event in
      self?.handle(event, for: appURL, watcherIdentifier: identifier)
    }
  }

  private func stopWatching() {
    watcherIdentifier += 1
    let cancellation = cancelWatcher
    cancelWatcher = nil
    cancellation?()
  }

  private func handle(
    _ event: DispatchSource.FileSystemEvent,
    for appURL: URL,
    watcherIdentifier: Int
  ) {
    guard watcherIdentifier == self.watcherIdentifier else { return }

    if event.contains(.delete) || event.contains(.rename) || event.contains(.revoke) {
      print("Invalidated", appURL.path)
      stopWatching()
      image = nil
      lastChecked = nil
    } else if event.contains(.write) {
      print("Modified", appURL.path)
      image = iconProvider(appURL)
    }
  }

  static func makeWatcher(
    appURL: URL,
    eventMask: DispatchSource.FileSystemEvent,
    eventHandler: @escaping (DispatchSource.FileSystemEvent) -> Void
  ) -> (() -> Void)? {
    let descriptor = open(appURL.path, O_EVTONLY)
    guard descriptor >= 0 else {
      let errorCode = errno
      print("Error code: \(errorCode)")
      print("Error message: \(String(cString: strerror(errorCode)))")
      return nil
    }

    let source = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: descriptor,
      eventMask: eventMask,
      queue: .main
    )
    source.setEventHandler {
      eventHandler(source.data)
    }
    source.setCancelHandler {
      close(descriptor)
    }
    source.resume()
    return { source.cancel() }
  }
}
