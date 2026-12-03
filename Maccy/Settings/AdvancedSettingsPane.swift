import AppKit
import SwiftUI
import Defaults
import UniformTypeIdentifiers

struct AdvancedSettingsPane: View {
  @State private var importExportStatus: String?
  @State private var importExportFailed = false

  var body: some View {
    VStack(alignment: .leading) {
      Text("Capture and automation")
        .font(.headline)
        .accessibilityAddTraits(.isHeader)
      Defaults.Toggle(key: .ignoreEvents) {
        Text("TurnOff", tableName: "AdvancedSettings")
      }
      .settingHelp(Text("TurnOff", tableName: "AdvancedSettings"), Text("Pause saving new copies. Existing history stays available."))
      Text("TurnOffDescription", tableName: "AdvancedSettings")
        .fixedSize(horizontal: false, vertical: true)
        .maccySettingsMutedText()
        .controlSize(.small)
      Text("TurnOffShellScript", tableName: "AdvancedSettings")
        .fixedSize(horizontal: false, vertical: true)
        .maccySettingsMutedText()
        .font(.system(size: 11, design: .monospaced))
        .controlSize(.small)
        .padding(.vertical, 2)
      Text("TurnOffViaMenuIconDescription", tableName: "AdvancedSettings")
        .fixedSize(horizontal: false, vertical: true)
        .maccySettingsMutedText()
        .controlSize(.small)
      Text("TurnOffNextShellScript", tableName: "AdvancedSettings")
        .fixedSize(horizontal: false, vertical: true)
        .maccySettingsMutedText()
        .font(.system(size: 11, design: .monospaced))
        .controlSize(.small)
        .padding(.vertical, 2)

      Divider()

      Text("Clipboard cleanup")
        .font(.headline)
        .accessibilityAddTraits(.isHeader)
      Defaults.Toggle(key: .clearOnQuit) {
        Text("ClearHistoryOnQuit", tableName: "AdvancedSettings")
      }
      .settingHelp(
        Text("ClearHistoryOnQuit", tableName: "AdvancedSettings"),
        Text("ClearHistoryOnQuitTooltip", tableName: "AdvancedSettings")
      )

      Defaults.Toggle(key: .clearSystemClipboard) {
        Text("ClearSystemClipboard", tableName: "AdvancedSettings")
      }
      .settingHelp(
        Text("ClearSystemClipboard", tableName: "AdvancedSettings"),
        Text("ClearSystemClipboardTooltip", tableName: "AdvancedSettings")
      )

      Divider()

      Text("ImportExport", tableName: "AdvancedSettings")
        .font(.headline)
        .accessibilityAddTraits(.isHeader)
      VStack(alignment: .leading) {
        Button(action: importOldMaccyHistory) {
          Text("ImportOldMaccyHistory", tableName: "AdvancedSettings")
        }
        .settingHelp(
          Text("ImportOldMaccyHistory", tableName: "AdvancedSettings"),
          Text("Choose an old Maccy Storage.sqlite file to import its history into the archive.")
        )
        Button(action: exportPortableArchive) {
          Text("ExportPortableArchive", tableName: "AdvancedSettings")
        }
        .settingHelp(
          Text("ExportPortableArchive", tableName: "AdvancedSettings"),
          Text("Save a portable copy of the archive and its payload files. The exported package can contain private clipboard history.")
        )
      }
      Text("ImportExportDescription", tableName: "AdvancedSettings")
        .fixedSize(horizontal: false, vertical: true)
        .maccySettingsMutedText()
        .controlSize(.small)
      if let importExportStatus {
        Text(importExportStatus)
          .fixedSize(horizontal: false, vertical: true)
          .foregroundStyle(importExportFailed ? .red : .green)
          .controlSize(.small)
      }
    }
    .frame(minWidth: 350, maxWidth: 450)
    .padding()
    .maccySettingsSectionBackground(inset: 8)
    .maccySettingsViewport(width: 510, preferredHeight: 490)
    .maccySettingsStyle()
  }

  private func importOldMaccyHistory() {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.canChooseFiles = true
    panel.allowedContentTypes = [UTType(filenameExtension: "sqlite") ?? .data]
    panel.message = String(localized: "ChooseOldMaccyHistory", table: "AdvancedSettings")

    guard panel.runModal() == .OK, let url = panel.url else { return }

    do {
      let database = try ArchiveDatabase.open()
      let report = try OldMaccyHistoryImporter().importHistory(from: url, into: database)
      importExportFailed = report.errorCount > 0
      importExportStatus = "Imported \(report.itemsImported) old Maccy items (\(report.representationsImported) representations). Errors: \(report.errorCount)."
    } catch {
      importExportFailed = true
      importExportStatus = error.localizedDescription
    }
  }

  private func exportPortableArchive() {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [UTType(filenameExtension: ArchivePortableExporter.fileExtension) ?? .folder]
    panel.canCreateDirectories = true
    panel.isExtensionHidden = false
    panel.nameFieldStringValue = ArchivePortableExporter.defaultArchiveName()
    panel.message = String(localized: "ChoosePortableArchiveDestination", table: "AdvancedSettings")

    guard panel.runModal() == .OK, let url = panel.url else { return }

    do {
      let database = try ArchiveDatabase.open()
      let exportedURL = try ArchivePortableExporter().export(
        database: database,
        databaseURL: ArchiveDatabase.defaultURL,
        payloadStore: ArchivePayloadStore(),
        to: url
      )
      importExportFailed = false
      importExportStatus = "Exported portable archive to \(exportedURL.path)."
    } catch {
      importExportFailed = true
      importExportStatus = error.localizedDescription
    }
  }
}

#Preview {
  AdvancedSettingsPane()
    .environment(\.locale, .init(identifier: "en"))
}
