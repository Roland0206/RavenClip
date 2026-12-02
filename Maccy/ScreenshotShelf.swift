import AppKit
import Defaults
import Observation

@MainActor
@Observable
final class ScreenshotShelf {
  static let shared = ScreenshotShelf()

  private(set) var isEnabled = false
  private(set) var folderName: String?
  private(set) var needsFolder = false
  var entries: [ScreenshotShelfEntries.Entry] { contents.visible }

  private var contents = ScreenshotShelfEntries()
  private let clock = ContinuousClock()
  private var watch: Task<Void, Never>?
  private var metadataRetry: Task<Void, Never>?
  private var expiry: Task<Void, Never>?
  private var folder: URL?
  private var folderIdentity: ScreenshotShelfFiles.Identity?
  private var captureStart = Date()

  func restore() {
    configure(Defaults[.screenshotShelfFolderBookmark])
  }

  func chooseFolder() async {
    let panel = NSOpenPanel()
    panel.message = String(localized: "Choose the folder where macOS saves your screenshots.")
    panel.prompt = String(localized: "Choose Folder")
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.canCreateDirectories = false
    panel.directoryURL = folder
    guard await panel.begin() == .OK, let url = panel.url else { return }

    do {
      let path = url.standardizedFileURL.resolvingSymlinksInPath().path
      // Don't let an accidental selection at or above the home folder become a watched folder.
      let home = FileManager.default.homeDirectory(forUser: NSUserName()) ?? FileManager.default.homeDirectoryForCurrentUser
      let homePath = home.standardizedFileURL.resolvingSymlinksInPath().path
      guard path != "/", homePath != path, !homePath.hasPrefix(path + "/") else {
        throw ScreenshotShelfFiles.AccessError.unavailable
      }
      let bookmark = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
      Defaults[.screenshotShelfFolderBookmark] = bookmark
      configure(bookmark)
    } catch {
      let alert = NSAlert()
      alert.messageText = String(localized: "Couldn't use this screenshot folder")
      alert.informativeText = String(localized: "Choose a specific folder such as Desktop or Pictures.")
      alert.runModal()
    }
  }

  func disable() {
    Defaults[.screenshotShelfFolderBookmark] = nil
    configure(nil)
  }

  func capturePauseChanged() {
    captureStart = Date()
    metadataRetry?.cancel()
    clearContents()
  }

  func copy(_ entry: ScreenshotShelfEntries.Entry) async -> Bool {
    let type = NSPasteboard.PasteboardType(entry.file.type)
    guard canCopy(entry, type: type), let folder, let folderIdentity else { return false }
    let data = await Task.detached(priority: .userInitiated) {
      try? ScreenshotShelfFiles.withFolderAccess(folder) {
        ScreenshotShelfFiles.readImage(entry.file, in: folder, identity: folderIdentity)
      }
    }.value
    guard !Task.isCancelled, canCopy(entry, type: type), let data else { return false }
    return Clipboard.shared.copyShelfScreenshot(data, type: type)
  }

  private func canCopy(_ entry: ScreenshotShelfEntries.Entry, type: NSPasteboard.PasteboardType) -> Bool {
    contents.visible.contains(entry) && entry.expiresAt > clock.now && allowedImageTypes.contains(type.rawValue)
  }

  private var allowedImageTypes: Set<String> {
    guard !Defaults[.ignoreEvents] else { return [] }
    // File metadata doesn't identify the app that was onscreen. Only attribute to macOS's capture agent.
    let listed = Defaults[.ignoredApps].contains("com.apple.screencaptureui")
    guard Defaults[.ignoreAllAppsExceptListed] == listed else { return [] }
    let types = Set(StorageType.images.types).intersection(Defaults[.enabledPasteboardTypes])
    return Set(types.map(\.rawValue))
      .subtracting(Defaults[.ignoredPasteboardTypes])
  }

  private func configure(_ bookmark: Data?) {
    watch?.cancel()
    watch = nil
    metadataRetry?.cancel()
    metadataRetry = nil
    clearContents()
    folder = nil
    folderIdentity = nil
    folderName = nil
    isEnabled = bookmark != nil
    needsFolder = false
    captureStart = Date()
    guard let bookmark else { return }
    do {
      var stale = false
      let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI, .withoutMounting],
                        relativeTo: nil, bookmarkDataIsStale: &stale)
      guard !stale else { throw ScreenshotShelfFiles.AccessError.unavailable }
      let path = URL(fileURLWithPath: url.path, isDirectory: true)
      folder = url
      folderName = path.lastPathComponent
      watch = Task { await watchFolder(url, path: path) }
    } catch {
      needsFolder = true
    }
  }

  private func watchFolder(_ scopedURL: URL, path: URL) async {
    do {
      let events = try await Task.detached(priority: .utility) {
        try ScreenshotShelfFolderEvents(scopedURL: scopedURL, directory: path)
      }.value
      defer { events.cancel() }
      guard !Task.isCancelled else { return }
      folderIdentity = events.identity
      try await scanFolder(scopedURL, path: path, identity: events.identity)
      for await _ in events.changes {
        try await clock.sleep(for: .milliseconds(150))
        try Task.checkCancellation()
        try await scanFolder(scopedURL, path: path, identity: events.identity)
      }
    } catch {
      guard !Task.isCancelled else { return }
      folderUnavailable()
    }
  }

  private func scanFolder(_ scopedURL: URL, path: URL, identity: ScreenshotShelfFiles.Identity) async throws {
    metadataRetry?.cancel()
    let types = allowedImageTypes
    guard !types.isEmpty else {
      let current = try await Task.detached(priority: .utility) {
        try ScreenshotShelfFiles.directoryIdentity(path)
      }.value
      try Task.checkCancellation()
      guard current == identity else {
        throw ScreenshotShelfFiles.AccessError.unavailable
      }
      captureStart = Date()
      clearContents()
      return
    }
    let start = captureStart
    let snapshot = try await Task.detached(priority: .utility) {
      try ScreenshotShelfFiles.withFolderAccess(scopedURL) {
        try ScreenshotShelfFiles.scan(path, identity: identity, after: start, now: Date())
      }
    }.value
    guard !Task.isCancelled, start == captureStart, types == allowedImageTypes else { return }
    apply(snapshot, types: types)
    guard snapshot.pending.contains(where: { types.contains($0.type) }) else { return }
    metadataRetry = Task {
      do {
        try await retryMetadata(snapshot, scopedURL: scopedURL, path: path, identity: identity, types: types)
      } catch {
        guard !Task.isCancelled else { return }
        watch?.cancel()
        folderUnavailable()
      }
    }
  }

  private func retryMetadata(
    _ initial: ScreenshotShelfFiles.Snapshot, scopedURL: URL, path: URL,
    identity: ScreenshotShelfFiles.Identity, types: Set<String>
  ) async throws {
    var snapshot = initial
    // Extended attributes can appear after the directory event without another directory change.
    for delay in [1, 2, 4, 8, 16, 24] {
      try await clock.sleep(for: .seconds(delay))
      let candidates = (snapshot.confirmed + snapshot.pending).filter { types.contains($0.type) }
      snapshot = try await Task.detached(priority: .utility) {
        try ScreenshotShelfFiles.withFolderAccess(scopedURL) {
          try ScreenshotShelfFiles.recheck(candidates, in: path, identity: identity, now: Date())
        }
      }.value
      guard !Task.isCancelled, types == allowedImageTypes else { return }
      apply(snapshot, types: types)
      if snapshot.pending.isEmpty { return }
    }
  }

  private func apply(_ snapshot: ScreenshotShelfFiles.Snapshot, types: Set<String>) {
    contents.update(snapshot.confirmed.filter { types.contains($0.type) }, wallTime: Date(), now: clock.now)
    scheduleExpiry()
  }

  private func folderUnavailable() {
    metadataRetry?.cancel()
    clearContents()
    folderIdentity = nil
    needsFolder = true
  }

  private func clearContents() {
    expiry?.cancel()
    expiry = nil
    contents = ScreenshotShelfEntries()
  }

  private func scheduleExpiry() {
    expiry?.cancel()
    guard let deadline = entries.map(\.expiresAt).min() else { return }
    expiry = Task {
      do {
        try await clock.sleep(until: deadline)
        try Task.checkCancellation()
      } catch {
        return
      }
      contents.expire(at: clock.now)
      scheduleExpiry()
    }
  }
}
