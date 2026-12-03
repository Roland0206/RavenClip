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
      .maccySettingsStyle()
  }

  @ViewBuilder
  private var storageSections: some View {
    if let archiveStore {
      Settings.Container(contentWidth: 450) {
        saveSection
        archiveUsageSection(store: archiveStore)
        archiveRetentionSection
        sortSection
      }
    } else {
      Settings.Container(contentWidth: 450) {
        saveSection
        legacySizeSection
        sortSection
      }
    }
  }

  private var saveSection: Settings.Section {
    Settings.Section(bottomDivider: true, label: { Text("Save", tableName: "StorageSettings") }) {
      Toggle(isOn: $viewModel.saveFiles) { Text("Files", tableName: "StorageSettings") }
      Toggle(isOn: $viewModel.saveImages) { Text("Images", tableName: "StorageSettings") }
      Toggle(isOn: $viewModel.saveText) { Text("Text", tableName: "StorageSettings") }
      Text("SaveDescription", tableName: "StorageSettings")
        .controlSize(.small)
        .maccySettingsMutedText(fallback: .secondary)
      Toggle(isOn: $recognizeTextInImages) { Text("RecognizeTextInImages", tableName: "StorageSettings") }
        .help(Text("RecognizeTextInImagesTooltip", tableName: "StorageSettings"))
    }
  }

  private var legacySizeSection: Settings.Section {
    Settings.Section(label: { Text("Size", tableName: "StorageSettings") }) {
      HStack {
        TextField("", value: $size, formatter: sizeFormatter)
          .frame(width: 80)
          .help(Text("SizeTooltip", tableName: "StorageSettings"))
        Stepper("", value: $size, in: 1...999).labelsHidden()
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
      .help(Text("SortByTooltip", tableName: "StorageSettings"))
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
        .help(Text("Refresh archive usage", tableName: "StorageSettings"))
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
    Settings.Section(label: { Text("Retention", tableName: "StorageSettings") }) {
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
          .help(Text("ArchiveMaximumItemCountTooltip", tableName: "StorageSettings"))
        Stepper("", value: $archiveMaximumItemCount, in: 0...999_999)
          .labelsHidden()
        if archiveMaximumItemCount == 0 { Text("Unlimited", tableName: "StorageSettings") }
      }
      VStack(alignment: .leading) {
        Button(action: applyPrivacyFriendlyPreset) {
          Text("PrivacyFriendlyPreset", tableName: "StorageSettings")
        }
        Button(action: applyTextForeverNonTextSevenDaysPreset) {
          Text("TextForeverNonTextSevenDaysPreset", tableName: "StorageSettings")
        }
      }
      .help(Text("RetentionPresetTooltip", tableName: "StorageSettings"))
    }
  }

  private func retentionPicker(_ title: String, selection: Binding<ArchiveRetentionPolicy>) -> some View {
    HStack {
      Text(title)
      Spacer()
      Picker("", selection: selection) {
        ForEach(ArchiveRetentionPolicy.allCases) { policy in
          Text(policy.description).tag(policy)
        }
      }
      .labelsHidden()
      .frame(width: 130, alignment: .trailing)
    }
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

#Preview {
  StorageSettingsPane()
    .environment(\.locale, .init(identifier: "en"))
}
