import AppKit
import Defaults

private let defaultIgnoredApps = [
  "com.1password.1password",
  "com.agilebits.onepassword",
  "com.agilebits.onepassword7",
  "com.bitwarden.desktop",
  "com.dashlane.dashlanephonefinal",
  "com.lastpass.LastPass",
  "org.keepassxc.keepassxc",
  "com.keepassx.keepassx",
  "in.sinew.Enpass-Desktop",
  "com.markmcguill.strongbox",
  "com.strongboxsafe.strongbox",
]

struct StorageType {
  static let files = StorageType(types: [.fileURL])
  static let images = StorageType(types: [.png, .tiff, .jpeg, .heic])
  static let text = StorageType(types: [.html, .rtf, .string])
  static let all = StorageType(types: files.types + images.types + text.types)

  var types: [NSPasteboard.PasteboardType]
}

extension Defaults.Keys {
  #if DEBUG
  static let testingSuiteName = "\(Bundle.main.bundleIdentifier ?? "org.p0deje.Maccy").uitests"
  private static let preferencesSuite = CommandLine.arguments.contains("enable-testing")
    ? (UserDefaults(suiteName: testingSuiteName) ?? .standard)
    : .standard
  #else
  private static let preferencesSuite = UserDefaults.standard
  #endif

  static let clearOnQuit = Key<Bool>("clearOnQuit", default: false)
  static let clearSystemClipboard = Key<Bool>("clearSystemClipboard", default: false)
  static let clipboardCheckInterval = Key<Double>(
    "clipboardCheckInterval", default: 0.5, suite: preferencesSuite
  )
  static let enabledPasteboardTypes = Key<Set<NSPasteboard.PasteboardType>>(
    "enabledPasteboardTypes", default: Set(StorageType.all.types), suite: preferencesSuite
  )
  static let highlightMatch = Key<HighlightMatch>("highlightMatch", default: .bold)
  static let ignoreAllAppsExceptListed = Key<Bool>(
    "ignoreAllAppsExceptListed", default: false, suite: preferencesSuite
  )
  static let ignoreEvents = Key<Bool>("ignoreEvents", default: false, suite: preferencesSuite)
  static let ignoreOnlyNextEvent = Key<Bool>("ignoreOnlyNextEvent", default: false, suite: preferencesSuite)
  static let ignoreRegexp = Key<[String]>("ignoreRegexp", default: [])
  static let ignoredApps = Key<[String]>("ignoredApps", default: defaultIgnoredApps)
  static let ignoredPasteboardTypes = Key<Set<String>>(
    "ignoredPasteboardTypes",
    default: Set([
      "Pasteboard generator type",
      "com.agilebits.onepassword",
      "com.typeit4me.clipping",
      "de.petermaurer.TransientPasteboardType",
      "net.antelle.keeweb"
    ])
  )
  static let imageMaxHeight = Key<Int>("imageMaxHeight", default: 40)
  static let recognizeTextInImages = Key<Bool>("recognizeTextInImages", default: false)
  static let archiveInlinePayloadThresholdBytes = Key<Int>(
    "archiveInlinePayloadThresholdBytes",
    default: 128 * 1024
  )
  static let archivePlainTextRetention = Key<ArchiveRetentionPolicy>(
    "archivePlainTextRetention",
    default: .forever
  )
  static let archiveRichTextAndWebContentRetention = Key<ArchiveRetentionPolicy>(
    "archiveRichTextAndWebContentRetention",
    default: .thirtyDays
  )
  static let archiveImageRetention = Key<ArchiveRetentionPolicy>(
    "archiveImageRetention",
    default: .sevenDays
  )
  static let archiveFileRetention = Key<ArchiveRetentionPolicy>(
    "archiveFileRetention",
    default: .thirtyDays
  )
  static let archiveOtherUnknownBinaryRetention = Key<ArchiveRetentionPolicy>(
    "archiveOtherUnknownBinaryRetention",
    default: .sevenDays
  )
  static let archiveTombstoneRetention = Key<ArchiveRetentionPolicy>(
    "archiveTombstoneRetention",
    default: .thirtyDays
  )
  static let archiveMaximumItemCount = Key<Int>("archiveMaximumItemCount", default: 0)
  static let archiveMaintenanceBatchLimit = Key<Int>("archiveMaintenanceBatchLimit", default: 200)
  static let archiveIncrementalVacuumPageCount = Key<Int>("archiveIncrementalVacuumPageCount", default: 16)
  static let lastReviewRequestedAt = Key<Date>("lastReviewRequestedAt", default: Date.now)
  static let menuIcon = Key<MenuIcon>("menuIcon", default: .maccy)
  static let migrations = Key<[String: Bool]>("migrations", default: [:])
  static let numberOfUsages = Key<Int>("numberOfUsages", default: 0)
  static let pasteByDefault = Key<Bool>("pasteByDefault", default: false, suite: preferencesSuite)
  static let pinTo = Key<PinsPosition>("pinTo", default: .top, suite: preferencesSuite)
  static let popupDisplayMode = Key<PopupDisplayMode>(
    "popupDisplayMode", default: .dialog, suite: preferencesSuite
  )
  static let popupPosition = Key<PopupPosition>("popupPosition", default: .cursor, suite: preferencesSuite)
  static let popupRecentPageSize = Key<Int>("popupRecentPageSize", default: 200, suite: preferencesSuite)
  static let popupScreen = Key<Int>("popupScreen", default: 0)
  static let previewDelay = Key<Int>("previewDelay", default: 200)
  static let autoOpenPreview = Key<Bool>("autoOpenPreview", default: true)
  static let removeFormattingByDefault = Key<Bool>(
    "removeFormattingByDefault", default: false, suite: preferencesSuite
  )
  static let searchMode = Key<Search.Mode>("searchMode", default: .exact, suite: preferencesSuite)
  static let showFooter = Key<Bool>("showFooter", default: true, suite: preferencesSuite)
  static let showInStatusBar = Key<Bool>("showInStatusBar", default: true, suite: preferencesSuite)
  static let showRecentCopyInMenuBar = Key<Bool>("showRecentCopyInMenuBar", default: false)
  static let showSearch = Key<Bool>("showSearch", default: true, suite: preferencesSuite)
  static let sidebarPosition = Key<SidebarPosition>(
    "sidebarPosition", default: .left, suite: preferencesSuite
  )
  static let sidebarSize = Key<SidebarSize>("sidebarSize", default: .fitContent, suite: preferencesSuite)
  static let searchVisibility = Key<SearchVisibility>("searchVisibility", default: .always)
  static let showSpecialSymbols = Key<Bool>("showSpecialSymbols", default: true)
  static let showTitle = Key<Bool>("showTitle", default: true, suite: preferencesSuite)
  static let size = Key<Int>("historySize", default: 200, suite: preferencesSuite)
  static let sortBy = Key<Sorter.By>("sortBy", default: .lastCopiedAt, suite: preferencesSuite)
  static let suppressClearAlert = Key<Bool>("suppressClearAlert", default: false, suite: preferencesSuite)
  static let windowSize = Key<NSSize>(
    "windowSize", default: NSSize(width: 450, height: 800), suite: preferencesSuite
  )
  static let windowPosition = Key<NSPoint>(
    "windowPosition", default: NSPoint(x: 0.5, y: 0.8), suite: preferencesSuite
  )
  static let showApplicationIcons = Key<Bool>("showApplicationIcons", default: false)
  static let showColorSwatches = Key<Bool>("showColorSwatches", default: true)
  static let previewWidth = Key<CGFloat>("previewWidth", default: 400, suite: preferencesSuite)
}
