import Defaults
import SwiftUI
import UniformTypeIdentifiers

struct ArchiveModeView: View {
  @RavenAppearance private var ravenPalette
  @State private var viewModel: ArchiveModeViewModel

  @MainActor
  init(viewModel: ArchiveModeViewModel? = nil) {
    _viewModel = State(initialValue: viewModel ?? ArchiveModeViewModel())
  }

  var body: some View {
    VStack(spacing: 0) {
      ArchiveModeToolbarView(viewModel: viewModel)

      ArchiveModeDivider()

      HStack(spacing: 0) {
        ArchiveModeResultsView(viewModel: viewModel)
          .frame(minWidth: 440, idealWidth: 540, maxWidth: .infinity)

        ArchiveModeDivider()

        ArchiveModePreviewView(viewModel: viewModel)
          .frame(minWidth: 320, idealWidth: 400, maxWidth: .infinity)
      }
    }
    .background(ravenPalette?.surface ?? Color(nsColor: .windowBackgroundColor))
    .foregroundColor(ravenPalette?.text)
    .tint(ravenPalette?.accent)
    .environment(\.ravenAppearancePalette, ravenPalette)
    .frame(minWidth: 820, minHeight: 540)
    .onKeyPress(.escape) {
      viewModel.cancelSearch() ? .handled : .ignored
    }
    .task(id: viewModel.searchInputs) {
      let revision = viewModel.searchRevision
      if viewModel.isSearching {
        try? await Task.sleep(for: .milliseconds(120))
      }
      guard !Task.isCancelled, viewModel.searchRevision == revision else { return }
      await viewModel.loadFirstPage()
    }
    .task(id: viewModel.selectedRowID) {
      await viewModel.loadSelectedPreview()
    }
  }
}

private struct ArchiveModeDivider: View {
  @Environment(\.ravenAppearancePalette) private var ravenPalette

  var body: some View {
    Divider()
      .overlay {
        if let ravenPalette { ravenPalette.frameEdge }
      }
  }
}

private struct ArchiveModeToolbarView: View {
  @Bindable var viewModel: ArchiveModeViewModel
  @FocusState private var searchFocused: Bool
  @Environment(\.controlActiveState) private var controlActiveState
  @Environment(\.ravenAppearancePalette) private var ravenPalette

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        VStack(alignment: .leading, spacing: 3) {
          Text("Clipboard Archive")
            .font(.title2.weight(.semibold))
          Text("Find and reuse older clipboard items.")
            .font(.caption)
            .themedForeground(ravenPalette?.mutedText, fallback: .secondary)
        }

        Spacer()

        ArchiveModeActionBar(viewModel: viewModel)
      }

      HStack(spacing: 12) {
        HStack(spacing: 10) {
          Image(systemName: "magnifyingglass")
            .themedForeground(ravenPalette?.mutedText, fallback: .secondary)
            .accessibilityHidden(true)
          TextField("Search archive", text: $viewModel.query, prompt: ravenPalette.map { palette in
            Text("Search archive").foregroundColor(palette.mutedText)
          })
            .foregroundColor(ravenPalette?.text)
            .textFieldStyle(.plain)
            .focused($searchFocused)
            .disableAutocorrection(true)
            .onSubmit {
              Task { await viewModel.performPrimaryAction() }
            }
            .onKeyPress(.downArrow) {
              viewModel.moveSelection(by: 1)
              return .handled
            }
            .onKeyPress(.upArrow) {
              viewModel.moveSelection(by: -1)
              return .handled
            }
          if !viewModel.query.isEmpty {
            Button {
              viewModel.query = ""
            } label: {
              Image(systemName: "xmark.circle.fill")
                .themedForeground(ravenPalette?.mutedText, fallback: .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Clear search")
            .help("Clear search")

            SearchStatusIndicator(status: viewModel.searchStatus)
          }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background {
          if let ravenPalette {
            ThemedSearchFieldBackground(
              palette: ravenPalette,
              isFocused: searchFocused && controlActiveState != .inactive
            )
          } else {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .fill(.quaternary.opacity(0.6))
          }
        }

        Picker("Item type", selection: $viewModel.contentFilter) {
          Text("All").tag(ArchiveContentFilter.all)
          Text("Text").tag(ArchiveContentFilter.text)
          Text("Images").tag(ArchiveContentFilter.images)
          Text("Files").tag(ArchiveContentFilter.files)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityLabel("Item type")
        .fixedSize()
      }
    }
    .padding(16)
    .background(ravenPalette?.section)
    .defaultFocus($searchFocused, true)
  }
}

private struct ArchiveModeActionBar: View {
  @Default(.pasteByDefault) private var pasteByDefault
  @Bindable var viewModel: ArchiveModeViewModel
  @State private var editedPin: PopupHistoryRow?
  @Environment(\.ravenAppearancePalette) private var ravenPalette

  var body: some View {
    HStack(spacing: 8) {
      if viewModel.state == .loading || viewModel.isLoadingNextPage {
        ProgressView()
          .controlSize(.small)
      }

      Text(pasteByDefault ? "↩ Paste" : "↩ Copy")
        .font(.caption)
        .themedForeground(ravenPalette?.mutedText, fallback: .secondary)
        .accessibilityLabel(pasteByDefault ? "Return to paste selected item" : "Return to copy selected item")
        .help(pasteByDefault ? "Press Return in search or the list to paste" : "Press Return in search or the list to copy")

      Button {
        Task { await viewModel.copySelected() }
      } label: {
        Label("Copy", systemImage: "doc.on.doc")
      }
      .disabled(!viewModel.canActOnSelection)

      Button {
        Task { await viewModel.copySelected(paste: true) }
      } label: {
        Label("Paste", systemImage: "arrow.turn.down.left")
      }
      .disabled(!viewModel.canActOnSelection)

      Button {
        Task { await viewModel.togglePinSelected() }
      } label: {
        Label(viewModel.selectedRow?.isPinned == true ? "Unpin" : "Pin", systemImage: "pin")
          .labelStyle(.iconOnly)
      }
      .help(viewModel.selectedRow?.isPinned == true ? "Unpin" : "Pin")
      .disabled(!viewModel.canActOnSelection)

      if let row = viewModel.selectedRow, row.isPinned, let store = viewModel.archivePinStore {
        Button { editedPin = row } label: {
          Label("Edit Pin", systemImage: "pin.circle").labelStyle(.iconOnly)
        }
        .help("Edit Pin")
        .popover(item: $editedPin) { editing in
          ArchivePinEditor(row: editing, store: store) { rows in
            Task { await viewModel.pinEditorDidSave(rows) }
          }
        }
      }

      Button(role: .destructive) {
        Task { await viewModel.deleteSelected() }
      } label: {
        Label("Delete", systemImage: "trash")
          .labelStyle(.iconOnly)
      }
      .help("Delete")
      .disabled(!viewModel.canActOnSelection)
    }
    .controlSize(.small)
  }
}

private struct ArchiveModeResultsView: View {
  @Bindable var viewModel: ArchiveModeViewModel
  @Environment(\.ravenAppearancePalette) private var ravenPalette

  var body: some View {
    VStack(spacing: 0) {
      ArchiveModeResultsHeaderView(viewModel: viewModel)

      ZStack {
        List(selection: $viewModel.selectedRowID) {
          ForEach(viewModel.rows) { row in
            resultRow(row)
              .tag(row.id)
          }
        }
        .listStyle(.inset)
        .scrollContentBackground(ravenPalette == nil ? .automatic : .hidden)
        .onKeyPress(.return, phases: .down) { press in
          guard press.modifiers.isEmpty, viewModel.canActOnSelection else { return .ignored }
          Task { await viewModel.performPrimaryAction() }
          return .handled
        }

        if viewModel.state == .loading && viewModel.rows.isEmpty {
          ArchiveModeLoadingView(title: viewModel.isSearching ? "Searching archive…" : "Loading archive…")
        } else if viewModel.state == .empty {
          ArchiveModeEmptyView(title: viewModel.emptyStateTitle, message: viewModel.emptyStateDescription)
        } else if case .failed(let message) = viewModel.state {
          ArchiveModeEmptyView(title: "Archive unavailable", message: message, systemImage: "exclamationmark.triangle")
        }
      }

      ArchiveModeDivider()

      ArchiveModeStatusView(viewModel: viewModel)
    }
  }

  @ViewBuilder
  private func resultRow(_ row: PopupHistoryRow) -> some View {
    let view = ArchiveModeRowView(row: row, isSelected: viewModel.selectedRowID == row.id)
    if let ravenPalette {
      // Cover the native selection background without replacing List's selection behavior.
      view.listRowBackground(ravenPalette.surface)
    } else {
      view
    }
  }
}

private struct ArchiveModeResultsHeaderView: View {
  @Bindable var viewModel: ArchiveModeViewModel
  @Environment(\.ravenAppearancePalette) private var ravenPalette

  var body: some View {
    HStack {
      Text(viewModel.modeTitle)
        .font(.headline)

      Spacer()

      Text("Showing \(viewModel.rows.count)")
        .font(.caption.weight(.medium))
        .themedForeground(ravenPalette?.mutedText, fallback: .secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background {
          if let ravenPalette {
            Capsule().fill(ravenPalette.field)
          } else {
            Capsule().fill(.quaternary)
          }
        }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .background(ravenPalette?.section ?? Color(nsColor: .controlBackgroundColor))
  }
}

private struct ArchiveModeRowView: View {
  let row: PopupHistoryRow
  let isSelected: Bool
  @Environment(\.ravenAppearancePalette) private var ravenPalette

  var body: some View {
    let title = row.title.safeLayoutTitle
    VStack(alignment: .leading, spacing: 7) {
      HStack(spacing: 8) {
        Label(row.isPinned ? "Pinned" : "Recent", systemImage: row.isPinned ? "pin.fill" : "clock")
          .labelStyle(.iconOnly)
          .foregroundStyle(row.isPinned ? ravenPalette?.accent ?? .accentColor : ravenPalette?.mutedText ?? .secondary)
          .frame(width: 16)

        Text(title.isEmpty ? "Untitled" : title)
          .font(.body.weight(.medium))
          .lineLimit(1)
          .truncationMode(.tail)

        Spacer(minLength: 8)

        Text(row.lastCopiedAt.formatted(date: .abbreviated, time: .shortened))
          .font(.caption)
          .themedForeground(ravenPalette?.mutedText, fallback: .secondary)
      }

      HStack(spacing: 6) {
        if let sourceApp = row.sourceAppName ?? row.applicationBundleIdentifier, !sourceApp.isEmpty {
          ArchiveModeBadge(systemImage: "app", text: sourceApp)
        }

        ArchiveModeBadge(systemImage: "number", text: "\(row.numberOfCopies)")

        if let pin = row.pin, !KeyShortcut.create(character: pin).isEmpty {
          ArchiveModeBadge(systemImage: "keyboard", text: pin.uppercased())
        }

        ForEach(row.contents.indices, id: \.self) { index in
          let content = row.contents[index]
          ArchiveModeBadge(
            systemImage: content.hasPayload ? "doc" : "doc.badge.questionmark",
            text: UTType(content.type)?.localizedDescription ?? content.type
          )
        }
      }
      .lineLimit(1)
    }
    .padding(.vertical, 6)
    .padding(.horizontal, ravenPalette == nil ? 0 : 7)
    .frame(maxWidth: ravenPalette == nil ? nil : .infinity, alignment: .leading)
    .background {
      if isSelected, let ravenPalette {
        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(ravenPalette.selection)
      }
    }
    .overlay(alignment: .leading) {
      if isSelected, let ravenPalette, ravenPalette.selectionRailWidth > 0 {
        Capsule()
          .fill(ravenPalette.accent)
          .frame(width: ravenPalette.selectionRailWidth)
          .padding(.leading, 1)
          .padding(.vertical, 4)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

private struct ArchiveModeBadge: View {
  let systemImage: String
  let text: String
  @Environment(\.ravenAppearancePalette) private var ravenPalette

  var body: some View {
    Label(text, systemImage: systemImage)
      .font(.caption2)
      .themedForeground(ravenPalette?.mutedText, fallback: .secondary)
      .padding(.horizontal, 6)
      .padding(.vertical, 3)
      .background {
        if let ravenPalette {
          Capsule().fill(ravenPalette.field)
        } else {
          Capsule().fill(.quaternary.opacity(0.8))
        }
      }
  }
}

private struct ArchiveModeStatusView: View {
  @Bindable var viewModel: ArchiveModeViewModel
  @Environment(\.ravenAppearancePalette) private var ravenPalette

  var body: some View {
    HStack(spacing: 10) {
      if viewModel.isLoadingNextPage {
        ProgressView()
          .controlSize(.small)
      }

      Text(statusText)
        .themedForeground(ravenPalette?.mutedText, fallback: .secondary)

      Spacer()

      Button(viewModel.isLoadingNextPage ? "Loading…" : "Show More") {
        Task { await viewModel.loadNextPage() }
      }
      .disabled(!viewModel.hasMore || viewModel.isLoadingNextPage || viewModel.state == .loading)
    }
    .font(.caption)
    .controlSize(.small)
    .padding(.horizontal, 16)
    .padding(.vertical, 9)
    .background(ravenPalette?.section ?? Color(nsColor: .controlBackgroundColor))
  }

  private var statusText: String {
    if viewModel.state == .loading || viewModel.rows.isEmpty { return "" }
    return viewModel.hasMore ? "More items available" : "No more items"
  }
}

private struct ArchiveModePreviewView: View {
  @Bindable var viewModel: ArchiveModeViewModel
  @Environment(\.ravenAppearancePalette) private var ravenPalette

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text("Preview")
          .font(.headline)
        Spacer()
        if viewModel.isLoadingPreview {
          ProgressView()
            .controlSize(.small)
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 10)
      .background(ravenPalette?.section ?? Color(nsColor: .controlBackgroundColor))

      ZStack {
        if viewModel.isLoadingPreview {
          ArchiveModeLoadingView(title: "Loading selected item…")
        } else if let error = viewModel.previewError {
          ArchiveModeEmptyView(title: "Preview unavailable", message: error, systemImage: "exclamationmark.triangle")
        } else if let item = viewModel.selectedItem {
          PreviewItemView(item: item, searchQuery: viewModel.query)
            .padding(16)
            .background {
              if let ravenPalette {
                let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                shape.fill(ravenPalette.field)
                  .overlay { shape.strokeBorder(ravenPalette.frameEdge, lineWidth: ravenPalette.outlineWidth) }
                  .allowsHitTesting(false)
                  .accessibilityHidden(true)
              }
            }
            .padding(ravenPalette == nil ? 0 : 12)
        } else {
          ArchiveModeEmptyView(
            title: "Select an item",
            message: "Choose an item to see its contents.",
            systemImage: "sidebar.right"
          )
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

private struct ArchiveModeLoadingView: View {
  let title: String
  @Environment(\.ravenAppearancePalette) private var ravenPalette

  var body: some View {
    VStack(spacing: 12) {
      ProgressView()
      Text(title)
        .font(.callout)
        .themedForeground(ravenPalette?.mutedText, fallback: .secondary)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

private struct ArchiveModeEmptyView: View {
  let title: String
  let message: String
  var systemImage = "tray"
  @Environment(\.ravenAppearancePalette) private var ravenPalette

  var body: some View {
    VStack(spacing: 10) {
      Image(systemName: systemImage)
        .font(.system(size: 34, weight: .regular))
        .themedForeground(ravenPalette?.mutedText, fallback: .tertiary)
      Text(title)
        .font(.headline)
      Text(message)
        .font(.callout)
        .themedForeground(ravenPalette?.mutedText, fallback: .secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 280)
    }
    .padding(24)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

#Preview {
  ArchiveModeView()
}
