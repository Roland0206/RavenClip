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

enum ArchiveTextCacheMode: String, Defaults.Serializable {
  case recentCount
  case recentAge
  case all
}

enum ArchiveTextCacheAgeUnit: String, Defaults.Serializable {
  case hours
  case days

  var seconds: TimeInterval {
    switch self {
    case .hours: return 3_600
    case .days: return 86_400
    }
  }
}

extension ArchiveTextCacheScope {
  static let recentCountRange = 1...100_000
  static let recentAgeValueRange = 1...365

  static var current: Self {
    switch Defaults[.archiveTextCacheMode] {
    case .recentCount:
      let range = recentCountRange
      let count = min(max(Defaults[.archiveTextCacheCount], range.lowerBound), range.upperBound)
      return .recentCount(count)
    case .recentAge:
      let range = recentAgeValueRange
      let value = min(max(Defaults[.archiveTextCacheAgeValue], range.lowerBound), range.upperBound)
      return .recentAge(TimeInterval(value) * Defaults[.archiveTextCacheAgeUnit].seconds)
    case .all:
      return .all
    }
  }
}

extension Defaults.Keys {
  #if DEBUG
  static let testingSuiteName = "\(Bundle.main.bundleIdentifier ?? "org.p0deje.Maccy").uitests"
  private static let preferencesSuite: UserDefaults = {
    guard TestingEnvironment.isEnabled else { return .standard }
    guard let suite = UserDefaults(suiteName: testingSuiteName) else {
      fatalError("Cannot open isolated test preferences")
    }
    return suite
  }()
  #else
  private static let preferencesSuite = UserDefaults.standard
  #endif

  static let clearOnQuit = Key<Bool>("clearOnQuit", default: false, suite: preferencesSuite)
  static let clearSystemClipboard = Key<Bool>("clearSystemClipboard", default: false, suite: preferencesSuite)
  static let clipboardCheckInterval = Key<Double>(
    "clipboardCheckInterval", default: 0.5, suite: preferencesSuite
  )
  static let enabledPasteboardTypes = Key<Set<NSPasteboard.PasteboardType>>(
    "enabledPasteboardTypes", default: Set(StorageType.all.types), suite: preferencesSuite
  )
  static let highlightMatch = Key<HighlightMatch>("highlightMatch", default: .bold, suite: preferencesSuite)
  static let ignoreAllAppsExceptListed = Key<Bool>(
    "ignoreAllAppsExceptListed", default: false, suite: preferencesSuite
  )
  static let ignoreEvents = Key<Bool>("ignoreEvents", default: false, suite: preferencesSuite)
  static let screenshotShelfFolderBookmark = Key<Data?>("screenshotShelfFolderBookmark", default: nil,
                                                         suite: preferencesSuite)
  static let ignoreOnlyNextEvent = Key<Bool>("ignoreOnlyNextEvent", default: false, suite: preferencesSuite)
  static let ignoreRegexp = Key<[String]>("ignoreRegexp", default: [], suite: preferencesSuite)
  static let ignoredApps = Key<[String]>("ignoredApps", default: defaultIgnoredApps, suite: preferencesSuite)
  static let ignoredPasteboardTypes = Key<Set<String>>(
    "ignoredPasteboardTypes",
    default: Set([
      "Pasteboard generator type",
      "com.agilebits.onepassword",
      "com.typeit4me.clipping",
      "de.petermaurer.TransientPasteboardType",
      "net.antelle.keeweb"
    ]), suite: preferencesSuite
  )
  static let imageMaxHeight = Key<Int>("imageMaxHeight", default: 40, suite: preferencesSuite)
  static let recognizeTextInImages = Key<Bool>("recognizeTextInImages", default: false, suite: preferencesSuite)
  static let archiveInlinePayloadThresholdBytes = Key<Int>(
    "archiveInlinePayloadThresholdBytes",
    default: 128 * 1024, suite: preferencesSuite
  )
  static let archivePlainTextRetention = Key<ArchiveRetentionPolicy>(
    "archivePlainTextRetention",
    default: .forever, suite: preferencesSuite
  )
  static let archiveRichTextAndWebContentRetention = Key<ArchiveRetentionPolicy>(
    "archiveRichTextAndWebContentRetention",
    default: .thirtyDays, suite: preferencesSuite
  )
  static let archiveImageRetention = Key<ArchiveRetentionPolicy>(
    "archiveImageRetention",
    default: .sevenDays, suite: preferencesSuite
  )
  static let archiveFileRetention = Key<ArchiveRetentionPolicy>(
    "archiveFileRetention",
    default: .thirtyDays, suite: preferencesSuite
  )
  static let archiveOtherUnknownBinaryRetention = Key<ArchiveRetentionPolicy>(
    "archiveOtherUnknownBinaryRetention",
    default: .sevenDays, suite: preferencesSuite
  )
  static let archiveTombstoneRetention = Key<ArchiveRetentionPolicy>(
    "archiveTombstoneRetention",
    default: .thirtyDays, suite: preferencesSuite
  )
  static let archiveMaximumItemCount = Key<Int>("archiveMaximumItemCount", default: 0, suite: preferencesSuite)
  static let archiveTextCacheMode = Key<ArchiveTextCacheMode>(
    "archiveTextCacheMode", default: .recentCount, suite: preferencesSuite
  )
  static let archiveTextCacheCount = Key<Int>("archiveTextCacheCount", default: 200, suite: preferencesSuite)
  static let archiveTextCacheAgeValue = Key<Int>("archiveTextCacheAgeValue", default: 7, suite: preferencesSuite)
  static let archiveTextCacheAgeUnit = Key<ArchiveTextCacheAgeUnit>(
    "archiveTextCacheAgeUnit", default: .days, suite: preferencesSuite
  )
  static let archiveMaintenanceBatchLimit = Key<Int>(
    "archiveMaintenanceBatchLimit", default: 200, suite: preferencesSuite
  )
  static let archiveIncrementalVacuumPageCount = Key<Int>(
    "archiveIncrementalVacuumPageCount", default: 16, suite: preferencesSuite
  )
  static let lastReviewRequestedAt = Key<Date>("lastReviewRequestedAt", default: Date.now, suite: preferencesSuite)
  static let menuIcon = Key<MenuIcon>("menuIcon", default: .maccy, suite: preferencesSuite)
  static let migrations = Key<[String: Bool]>("migrations", default: [:], suite: preferencesSuite)
  static let numberOfUsages = Key<Int>("numberOfUsages", default: 0, suite: preferencesSuite)
  static let pasteByDefault = Key<Bool>("pasteByDefault", default: false, suite: preferencesSuite)
  static let pinTo = Key<PinsPosition>("pinTo", default: .top, suite: preferencesSuite)
  static let popupDisplayMode = Key<PopupDisplayMode>(
    "popupDisplayMode", default: .dialog, suite: preferencesSuite
  )
  static let popupPosition = Key<PopupPosition>("popupPosition", default: .cursor, suite: preferencesSuite)
  static let popupRecentPageSize = Key<Int>("popupRecentPageSize", default: 200, suite: preferencesSuite)
  static let popupScreen = Key<Int>("popupScreen", default: 0, suite: preferencesSuite)
  // An unset theme still follows the legacy switch; explicit Native overrides it.
  static let maccyTheme = Key<MaccyTheme?>("maccyTheme", default: nil, suite: preferencesSuite)
  static let maccyAppearanceMode = Key<MaccyAppearanceMode>("maccyAppearanceMode", default: .system, suite: preferencesSuite)
  static let useRavenAppearance = Key<Bool>("useRavenAppearance", default: false, suite: preferencesSuite)
  static let previewDelay = Key<Int>("previewDelay", default: 200, suite: preferencesSuite)
  static let autoOpenPreview = Key<Bool>("autoOpenPreview", default: true, suite: preferencesSuite)
  static let removeFormattingByDefault = Key<Bool>(
    "removeFormattingByDefault", default: false, suite: preferencesSuite
  )
  static let searchMode = Key<Search.Mode>("searchMode", default: .exact, suite: preferencesSuite)
  static let showFooter = Key<Bool>("showFooter", default: true, suite: preferencesSuite)
  static let showInStatusBar = Key<Bool>("showInStatusBar", default: true, suite: preferencesSuite)
  static let showRecentCopyInMenuBar = Key<Bool>("showRecentCopyInMenuBar", default: false, suite: preferencesSuite)
  static let showSearch = Key<Bool>("showSearch", default: true, suite: preferencesSuite)
  static let sidebarPosition = Key<SidebarPosition>(
    "sidebarPosition", default: .left, suite: preferencesSuite
  )
  static let sidebarSize = Key<SidebarSize>("sidebarSize", default: .fitContent, suite: preferencesSuite)
  static let searchVisibility = Key<SearchVisibility>("searchVisibility", default: .always, suite: preferencesSuite)
  static let showSpecialSymbols = Key<Bool>("showSpecialSymbols", default: true, suite: preferencesSuite)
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
  static let showApplicationIcons = Key<Bool>("showApplicationIcons", default: false, suite: preferencesSuite)
  static let showColorSwatches = Key<Bool>("showColorSwatches", default: true, suite: preferencesSuite)
  static let previewWidth = Key<CGFloat>("previewWidth", default: 400, suite: preferencesSuite)
}
