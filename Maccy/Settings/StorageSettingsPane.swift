import SwiftUI
import Defaults
import enum Settings.Settings

struct StorageSettingsPane: View {
  @Observable
  class ViewModel {
    var saveFiles = false {
      didSet {
        Defaults.withoutPropagation {
          if saveFiles {
            Defaults[.enabledPasteboardTypes].formUnion(StorageType.files.types)
          } else {
            Defaults[.enabledPasteboardTypes].subtract(StorageType.files.types)
          }
        }
      }
    }

    var saveImages = false {
      didSet {
        Defaults.withoutPropagation {
          if saveImages {
            Defaults[.enabledPasteboardTypes].formUnion(StorageType.images.types)
          } else {
            Defaults[.enabledPasteboardTypes].subtract(StorageType.images.types)
          }
        }
      }
    }

    var saveText = false {
      didSet {
        Defaults.withoutPropagation {
          if saveText {
            Defaults[.enabledPasteboardTypes].formUnion(StorageType.text.types)
          } else {
            Defaults[.enabledPasteboardTypes].subtract(StorageType.text.types)
          }
        }
      }
    }

    private var observer: Defaults.Observation?

    init() {
      observer = Defaults.observe(.enabledPasteboardTypes) { change in
        self.saveFiles = change.newValue.isSuperset(of: StorageType.files.types)
        self.saveImages = change.newValue.isSuperset(of: StorageType.images.types)
        self.saveText = change.newValue.isSuperset(of: StorageType.text.types)
      }
    }

    deinit {
      observer?.invalidate()
    }
  }

  @Default(.size) private var size
  @Default(.sortBy) private var sortBy
  @Default(.recognizeTextInImages) private var recognizeTextInImages
  @Default(.archivePlainTextRetention) private var plainTextRetention
  @Default(.archiveRichTextAndWebContentRetention) private var richTextAndWebContentRetention
  @Default(.archiveImageRetention) private var imageRetention
  @Default(.archiveFileRetention) private var fileRetention
  @Default(.archiveOtherUnknownBinaryRetention) private var otherUnknownBinaryRetention
  @Default(.archiveMaximumItemCount) private var archiveMaximumItemCount
  @Default(.archiveTextCacheMode) private var searchCacheMode
  @Default(.archiveTextCacheCount) private var searchCacheCount
  @Default(.archiveTextCacheAgeValue) private var searchCacheAgeValue
  @Default(.archiveTextCacheAgeUnit) private var searchCacheAgeUnit

  @State private var viewModel = ViewModel()
  @State private var archiveUsage: ArchiveStorageUsage?
  @State private var usageUnavailable = false
  @State private var usageRevision = 0

  private var archiveStore: ArchivePopupHistoryStore? { History.shared.activeArchiveStore }

  private let sizeFormatter: NumberFormatter = {
    let formatter = NumberFormatter()
    formatter.minimum = 1
    formatter.maximum = 999
    return formatter
  }()

  private let archiveCountFormatter: NumberFormatter = {
    let formatter = NumberFormatter()
    formatter.minimum = 0
    formatter.maximum = 999_999
    return formatter
  }()

  var body: some View {
    storageSections
      .maccySettingsSectionBackground(inset: 8)
      .maccySettingsViewport(width: 510)
      .maccySettingsStyle()
  }

  @ViewBuilder
  private var storageSections: some View {
    if let archiveStore {
      Settings.Container(contentWidth: 450) {
        settingsGroupHeading("Capture")
        saveSection
        settingsGroupHeading("Archive and retention")
        archiveUsageSection(store: archiveStore)
        archiveRetentionSection
        settingsGroupHeading("Search cache")
        archiveSearchCacheSection
        settingsGroupHeading("History list")
        sortSection
      }
    } else {
      Settings.Container(contentWidth: 450) {
        settingsGroupHeading("Capture")
        saveSection
        settingsGroupHeading("History list")
        legacySizeSection
        sortSection
      }
    }
  }

  private var saveSection: Settings.Section {
    Settings.Section(bottomDivider: true, label: { Text("Save", tableName: "StorageSettings") }) {
      Toggle(isOn: $viewModel.saveFiles) { Text("Files", tableName: "StorageSettings") }
        .settingHelp(Text("Files", tableName: "StorageSettings"), Text("Save file references copied from Finder and other apps, not the contents of the files."))
      Toggle(isOn: $viewModel.saveImages) { Text("Images", tableName: "StorageSettings") }
        .settingHelp(Text("Images", tableName: "StorageSettings"), Text("Save image data when you copy an image."))
      Toggle(isOn: $viewModel.saveText) { Text("Text", tableName: "StorageSettings") }
        .settingHelp(Text("Text", tableName: "StorageSettings"), Text("Save supported text, including plain text, HTML, and rich text."))
      Text("SaveDescription", tableName: "StorageSettings")
        .controlSize(.small)
        .maccySettingsMutedText(fallback: .secondary)
      Toggle(isOn: $recognizeTextInImages) { Text("RecognizeTextInImages", tableName: "StorageSettings") }
        .settingHelp(Text("RecognizeTextInImages", tableName: "StorageSettings"), Text("RecognizeTextInImagesTooltip", tableName: "StorageSettings"))
    }
  }

  private var legacySizeSection: Settings.Section {
    Settings.Section(label: { Text("Size", tableName: "StorageSettings") }) {
      HStack {
        TextField("", value: $size, formatter: sizeFormatter)
          .frame(width: 80)
        Stepper("", value: $size, in: 1...999).labelsHidden()
        SettingInfoButton(title: Text("Size", tableName: "StorageSettings"), explanation: Text("SizeTooltip", tableName: "StorageSettings"))
        Text(Storage.shared.size)
          .controlSize(.small)
          .maccySettingsMutedText(fallback: .secondary)
          .help(Text("CurrentSizeTooltip", tableName: "StorageSettings"))
      }
    }
  }

  private var sortSection: Settings.Section {
    Settings.Section(label: { Text("SortBy", tableName: "StorageSettings") }) {
      Picker("", selection: $sortBy) {
        ForEach(Sorter.By.allCases) { mode in
          Text(mode.description)
        }
      }
      .labelsHidden()
      .frame(width: 160, alignment: .leading)
      .settingHelp(
        Text("SortBy", tableName: "StorageSettings"),
        Text("Choose how to order the recent list: by last copy, first copy, or copy count. Search results use their own ranking.")
      )
    }
  }

  private func archiveUsageSection(store: ArchivePopupHistoryStore) -> Settings.Section {
    Settings.Section(label: { Text("Archive", tableName: "StorageSettings") }) {
      HStack {
        if let archiveUsage {
          let bytes = ByteCountFormatter.string(fromByteCount: archiveUsage.totalBytes, countStyle: .file)
          Text(String.localizedStringWithFormat(
            NSLocalizedString("Items: %ld · %@ on disk", tableName: "StorageSettings", comment: "Item count and file size"),
            archiveUsage.itemCount, bytes
          ))
        } else if usageUnavailable {
          Text("Storage usage unavailable", tableName: "StorageSettings")
        } else {
          ProgressView().controlSize(.small)
        }
        Button { usageRevision += 1 } label: {
          Label { Text("Refresh archive usage", tableName: "StorageSettings") } icon: { Image(systemName: "arrow.clockwise") }
        }
        .labelStyle(.iconOnly)
        .settingHelp(
          Text("Archive", tableName: "StorageSettings"),
          Text("Shows the visible item count and on-disk archive size, including payload files. Refresh to recalculate after copies or cleanup.")
        )
      }
      .task(id: usageRevision) {
        do {
          let usage = try await store.storageUsage()
          try Task.checkCancellation()
          archiveUsage = usage
          usageUnavailable = false
        } catch {
          guard !Task.isCancelled else { return }
          archiveUsage = nil
          usageUnavailable = true
        }
      }
    }
  }

  private var archiveRetentionSection: Settings.Section {
    Settings.Section(bottomDivider: true, label: { Text("Retention", tableName: "StorageSettings") }) {
      Text("Limits apply to unpinned items. Pinned items are kept until you delete them.", tableName: "StorageSettings")
        .controlSize(.small)
        .maccySettingsMutedText(fallback: .secondary)
      retentionPicker("Plain text", selection: $plainTextRetention)
      retentionPicker("Rich text & web content", selection: $richTextAndWebContentRetention)
      retentionPicker("Images", selection: $imageRetention)
      retentionPicker("Files", selection: $fileRetention)
      retentionPicker("Other / unknown binary", selection: $otherUnknownBinaryRetention)

      HStack {
        Text("Unpinned item limit:", tableName: "StorageSettings")
        TextField("", value: $archiveMaximumItemCount, formatter: archiveCountFormatter)
          .frame(width: 80)
        Stepper("", value: $archiveMaximumItemCount, in: 0...999_999)
          .labelsHidden()
        if archiveMaximumItemCount == 0 { Text("Unlimited", tableName: "StorageSettings") }
      }
      .settingHelp(
        Text("Unpinned item limit:", tableName: "StorageSettings"),
        Text("ArchiveMaximumItemCountTooltip", tableName: "StorageSettings")
      )
      VStack(alignment: .leading) {
        Button(action: applyPrivacyFriendlyPreset) {
          Text("PrivacyFriendlyPreset", tableName: "StorageSettings")
        }
        .settingHelp(
          Text("PrivacyFriendlyPreset", tableName: "StorageSettings"),
          Text("Keep plain text forever, rich text and files for 30 days, and images and other content for 7 days. Changes the retention settings only.")
        )
        Button(action: applyTextForeverNonTextSevenDaysPreset) {
          Text("TextForeverNonTextSevenDaysPreset", tableName: "StorageSettings")
        }
        .settingHelp(
          Text("TextForeverNonTextSevenDaysPreset", tableName: "StorageSettings"),
          Text("Keep plain text forever and all other categories for 7 days. Changes the retention settings only.")
        )
      }
    }
  }

  private func retentionPicker(_ title: LocalizedStringKey, selection: Binding<ArchiveRetentionPolicy>) -> some View {
    HStack {
      Text(title, tableName: "StorageSettings")
      Spacer()
      Picker("", selection: selection) {
        ForEach(ArchiveRetentionPolicy.allCases) { policy in
          Text(policy.description).tag(policy)
        }
      }
      .labelsHidden()
      .frame(width: 130, alignment: .trailing)
    }
    .settingHelp(
      Text(title, tableName: "StorageSettings"),
      Text("Choose when unpinned items in this category expire. Forever disables age-based expiry; the unpinned item limit still applies.")
    )
  }

  private func applyPrivacyFriendlyPreset() {
    plainTextRetention = .forever
    richTextAndWebContentRetention = .thirtyDays
    imageRetention = .sevenDays
    fileRetention = .thirtyDays
    otherUnknownBinaryRetention = .sevenDays
  }

  private func applyTextForeverNonTextSevenDaysPreset() {
    plainTextRetention = .forever
    richTextAndWebContentRetention = .sevenDays
    imageRetention = .sevenDays
    fileRetention = .sevenDays
    otherUnknownBinaryRetention = .sevenDays
  }
}

private extension StorageSettingsPane {
  private static let searchCacheCountFormatter = searchCacheFormatter(in: ArchiveTextCacheScope.recentCountRange)
  private static let searchCacheAgeFormatter = searchCacheFormatter(in: ArchiveTextCacheScope.recentAgeValueRange)

  private var archiveSearchCacheSection: Settings.Section {
    Settings.Section(bottomDivider: true, label: { Text("Scope:") }) {
      Picker(selection: $searchCacheMode) {
        Text("Latest items", tableName: "StorageSettings").tag(ArchiveTextCacheMode.recentCount)
        Text("Last hours or days", tableName: "StorageSettings").tag(ArchiveTextCacheMode.recentAge)
        Text("All items", tableName: "StorageSettings").tag(ArchiveTextCacheMode.all)
      } label: {
        Text("Search cache scope", tableName: "StorageSettings")
      }
      .labelsHidden()
      .settingHelp(Text("Search cache scope", tableName: "StorageSettings"), searchCacheDescription)

      switch searchCacheMode {
      case .recentCount:
        searchCacheNumberInput(
          Text("Number of recent items", tableName: "StorageSettings"),
          value: $searchCacheCount,
          range: ArchiveTextCacheScope.recentCountRange,
          formatter: Self.searchCacheCountFormatter,
          explanation: Text("Keep this many of the most recently copied items in the fast search index. Older items are still searchable in the archive.")
        )
      case .recentAge:
        HStack {
          searchCacheNumberInput(
            Text("Time span", tableName: "StorageSettings"),
            value: $searchCacheAgeValue,
            range: ArchiveTextCacheScope.recentAgeValueRange,
            formatter: Self.searchCacheAgeFormatter,
            explanation: Text("Keep items last copied within this time window in the fast search index.")
          )
          Picker(selection: $searchCacheAgeUnit) {
            Text("Hours", tableName: "StorageSettings").tag(ArchiveTextCacheAgeUnit.hours)
            Text("Days", tableName: "StorageSettings").tag(ArchiveTextCacheAgeUnit.days)
          } label: {
            Text("Time unit", tableName: "StorageSettings")
          }
          .labelsHidden()
          .settingHelp(Text("Time unit", tableName: "StorageSettings"), Text("Interpret the cache time span in hours or days."))
        }
      case .all:
        EmptyView()
      }

      searchCacheDescription
        .fixedSize(horizontal: false, vertical: true)
        .controlSize(.small)
        .maccySettingsMutedText(fallback: .secondary)
      archiveSearchCacheUsage
        .controlSize(.small)
        .maccySettingsMutedText(fallback: .secondary)
    }
  }

  private var searchCacheDescription: Text {
    Text(
      """
      Keeps searchable text in memory for fast search. Original clipboard payloads are not cached. \
      This does not change visible page size or disk retention. \
      Building the cache for all items may take a moment.
      """,
      tableName: "StorageSettings"
    )
  }

  private func searchCacheNumberInput(
    _ label: Text, value: Binding<Int>, range: ClosedRange<Int>, formatter: NumberFormatter, explanation: Text
  ) -> some View {
    HStack {
      TextField("", value: value, formatter: formatter)
        .frame(width: 80)
        .accessibilityLabel(label)
      Stepper(value: value, in: range) { label }
        .labelsHidden()
    }
    .settingHelp(label, explanation)
  }

  private static func searchCacheFormatter(in range: ClosedRange<Int>) -> NumberFormatter {
    let formatter = NumberFormatter()
    formatter.minimum = NSNumber(value: range.lowerBound)
    formatter.maximum = NSNumber(value: range.upperBound)
    formatter.allowsFloats = false
    return formatter
  }

  @ViewBuilder
  private var archiveSearchCacheUsage: some View {
    if let usage = History.shared.textCacheUsage {
      let bytes = ByteCountFormatter.string(fromByteCount: usage.estimatedBytes, countStyle: .memory)
      Text(String.localizedStringWithFormat(
        NSLocalizedString(
          "Cached items: %ld · Estimated RAM: %@", tableName: "StorageSettings",
          comment: "Cached item count and estimated RAM"
        ),
        usage.itemCount, bytes
      ))
    } else {
      Text("Search cache usage is loading or unavailable.", tableName: "StorageSettings")
    }
  }
}

#Preview {
  StorageSettingsPane()
    .environment(\.locale, .init(identifier: "en"))
}
