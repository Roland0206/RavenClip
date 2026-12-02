import SwiftUI

struct ScreenshotShelfView: View {
  static let copyLatestShortcut = KeyboardShortcut("s", modifiers: [.command, .option])

  @Environment(AppState.self) private var appState
  @State private var shelf = ScreenshotShelf.shared
  @State private var copyFailed = false

  var body: some View {
    let rows = Array(shelf.entries.prefix(3))
    VStack(alignment: .leading, spacing: 2) {
      if !rows.isEmpty {
        Text("Temporary Screenshots")
          .font(.caption)
          .foregroundStyle(.secondary)
          .accessibilityAddTraits(.isHeader)
        ForEach(rows) { entry in
          HStack {
            Image(systemName: "camera.viewfinder")
              .accessibilityHidden(true)
            Text(entry.file.url.deletingPathExtension().lastPathComponent)
              .lineLimit(1)
              .truncationMode(.middle)
            Spacer(minLength: 4)
            Button {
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
                if entry == rows.first {
                  Text(verbatim: "⌥⌘S").foregroundStyle(.secondary)
                }
              }
            }
            .keyboardShortcut(entry == rows.first ? Self.copyLatestShortcut : nil)
            .accessibilityLabel(Text("Copy \(entry.file.url.lastPathComponent)"))
            .help(entry == rows.first ? Text("Copy screenshot (⌥⌘S)") : Text("Copy screenshot"))
            .controlSize(.small)
          }
        }
      }
    }
    .padding(.horizontal, Popup.horizontalSeparatorPadding)
    .padding(.vertical, rows.isEmpty ? 0 : Popup.verticalSeparatorPadding)
    .alert("Couldn't copy screenshot", isPresented: $copyFailed) {
      Button("OK", role: .cancel) {}
    } message: {
      Text("The screenshot may be unavailable, expired, or too large to copy.")
    }
    .onChange(of: rows.count) {
      appState.popup.needsResize = true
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

    Text("Choose your macOS screenshot save folder. Nothing is copied until you choose Copy.")
      .font(.caption)
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)

    if shelf.isEnabled {
      HStack {
        Button("Choose Folder…", action: chooseFolder)
          .disabled(isChoosing)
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
