import SwiftUI

struct ScreenshotShelfView: View {
  static let copyLatestShortcut = KeyboardShortcut("s", modifiers: [.command, .option])

  @Environment(AppState.self) private var appState
  @Environment(\.ravenAppearancePalette) private var ravenPalette
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var shelf = ScreenshotShelf.shared
  @State private var copyFailed = false

  var body: some View {
    let rows = Array(shelf.entries.prefix(3))
    VStack(alignment: .leading, spacing: 2) {
      if !rows.isEmpty {
        Text("Temporary Screenshots")
          .font(.caption)
          .themedForeground(ravenPalette?.mutedText, fallback: .secondary)
          .accessibilityAddTraits(.isHeader)
        ForEach(rows) { entry in
          HStack {
            Image(systemName: "camera.viewfinder")
              .foregroundColor(ravenPalette?.accent)
              .accessibilityHidden(true)
            Text(entry.file.url.deletingPathExtension().lastPathComponent)
              .foregroundColor(ravenPalette?.text)
              .lineLimit(1)
              .truncationMode(.middle)
            Spacer(minLength: 4)
            copyButton(entry, isLatest: entry == rows.first)
          }
        }
      }
    }
    .padding(.horizontal, Popup.horizontalSeparatorPadding)
    .padding(.vertical, rows.isEmpty ? 0 : Popup.verticalSeparatorPadding)
    .background {
      if !rows.isEmpty, let ravenPalette {
        let shape = RoundedRectangle(cornerRadius: Popup.cornerRadius, style: .continuous)
        shape.fill(ravenPalette.section)
          .overlay { shape.strokeBorder(ravenPalette.frameEdge, lineWidth: ravenPalette.outlineWidth) }
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
    }
    .alert("Couldn't copy screenshot", isPresented: $copyFailed) {
      Button("OK", role: .cancel) {}
    } message: {
      Text("The screenshot may be unavailable, expired, or too large to copy.")
    }
    .onChange(of: rows.count) {
      appState.popup.needsResize = true
    }
  }

  private var allowsGlassCopyButton: Bool {
    if #available(macOS 26.0, *) {
      ravenPalette != nil && !reduceTransparency && contrast != .increased
    } else {
      false
    }
  }

  @ViewBuilder
  private func copyButton(_ entry: ScreenshotShelfEntries.Entry, isLatest: Bool) -> some View {
    let useGlass = allowsGlassCopyButton
    let button = Button {
      Task {
        if await shelf.copy(entry) {
          appState.popup.close()
        } else {
          copyFailed = true
        }
      }
    } label: {
      HStack(spacing: 4) {
        Text("Copy")
          .foregroundColor(useGlass ? nil : ravenPalette?.text)
        if isLatest {
          Text(verbatim: "⌥⌘S")
            .themedForeground(useGlass ? nil : ravenPalette?.mutedText, fallback: .secondary)
        }
      }
    }
    .keyboardShortcut(isLatest ? Self.copyLatestShortcut : nil)
    .accessibilityLabel(Text("Copy \(entry.file.url.lastPathComponent)"))
    .help(isLatest ? Text("Copy screenshot (⌥⌘S)") : Text("Copy screenshot"))
    .controlSize(.small)

    if #available(macOS 26.0, *), useGlass {
      button.buttonStyle(.glass)
    } else if ravenPalette != nil {
      button.buttonStyle(.bordered)
    } else {
      button
    }
  }
}

struct ScreenshotShelfSettingsView: View {
  @State private var shelf = ScreenshotShelf.shared
  @State private var isChoosing = false

  var body: some View {
    Toggle("Keep screenshots for one minute", isOn: Binding(
      get: { shelf.isEnabled },
      set: { enabled in
        if enabled { chooseFolder() } else { shelf.disable() }
      }
    ))
    .disabled(isChoosing)
    .settingHelp(
      Text("Keep screenshots for one minute"),
      Text("Show new macOS screenshots from the chosen folder for one minute. Files are not deleted or copied automatically.")
    )

    Text("Choose your macOS screenshot save folder. Nothing is copied until you choose Copy.")
      .font(.caption)
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)

    if shelf.isEnabled {
      HStack {
        Button("Choose Folder…", action: chooseFolder)
          .disabled(isChoosing)
          .settingHelp(Text("Screenshot folder"), Text("Choose the folder where macOS already saves screenshots. This does not change the macOS save location."))
        if shelf.needsFolder {
          Text("Folder unavailable. Choose it again.")
            .foregroundStyle(.secondary)
        } else if let name = shelf.folderName {
          Text(name)
            .lineLimit(1)
            .foregroundStyle(.secondary)
        }
      }
    }
  }

  private func chooseFolder() {
    guard !isChoosing else { return }
    isChoosing = true
    Task {
      defer { isChoosing = false }
      await shelf.chooseFolder()
    }
  }
}
