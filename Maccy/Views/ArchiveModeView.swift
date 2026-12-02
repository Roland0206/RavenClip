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

      Divider()

      HStack(spacing: 0) {
        ArchiveModeResultsView(viewModel: viewModel)
          .frame(minWidth: 440, idealWidth: 540, maxWidth: .infinity)

        Divider()

        ArchiveModePreviewView(viewModel: viewModel)
          .frame(minWidth: 320, idealWidth: 400, maxWidth: .infinity)
      }
    }
    .background(ravenPalette?.surface ?? Color(nsColor: .windowBackgroundColor))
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
            .foregroundStyle(.secondary)
        }

        Spacer()

        ArchiveModeActionBar(viewModel: viewModel)
      }

      HStack(spacing: 12) {
        HStack(spacing: 10) {
          Image(systemName: "magnifyingglass")
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
          TextField("Search archive", text: $viewModel.query)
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
                .foregroundStyle(.secondary)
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
          let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
          if let ravenPalette {
            shape.fill(ravenPalette.field)
              .overlay {
                ravenPalette.searchOutline(isFocused: searchFocused && controlActiveState != .inactive)
              }
          } else {
            shape.fill(.quaternary.opacity(0.6))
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
    .defaultFocus($searchFocused, true)
  }
}

private struct ArchiveModeActionBar: View {
  @Default(.pasteByDefault) private var pasteByDefault
  @Bindable var viewModel: ArchiveModeViewModel

  var body: some View {
    HStack(spacing: 8) {
      if viewModel.state == .loading || viewModel.isLoadingNextPage {
        ProgressView()
          .controlSize(.small)
      }

      Text(pasteByDefault ? "↩ Paste" : "↩ Copy")
        .font(.caption)
        .foregroundStyle(.secondary)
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
            ArchiveModeRowView(row: row, isSelected: viewModel.selectedRowID == row.id)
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

      Divider()

      ArchiveModeStatusView(viewModel: viewModel)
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
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.quaternary, in: Capsule())
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .background(ravenPalette?.field ?? Color(nsColor: .controlBackgroundColor))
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
        if let ravenPalette {
          Image(systemName: "checkmark")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(ravenPalette.accent)
            .frame(width: 14, height: 14)
            .background(ravenPalette.selection, in: Circle())
            .opacity(isSelected ? 1 : 0)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
        }

        Label(row.isPinned ? "Pinned" : "Recent", systemImage: row.isPinned ? "pin.fill" : "clock")
          .labelStyle(.iconOnly)
          .foregroundStyle(row.isPinned ? Color.accentColor : Color.secondary)
          .frame(width: 16)

        Text(title.isEmpty ? "Untitled" : title)
          .font(.body.weight(.medium))
          .lineLimit(1)
          .truncationMode(.tail)

        Spacer(minLength: 8)

        Text(row.lastCopiedAt.formatted(date: .abbreviated, time: .shortened))
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      HStack(spacing: 6) {
        if let sourceApp = row.sourceAppName ?? row.applicationBundleIdentifier, !sourceApp.isEmpty {
          ArchiveModeBadge(systemImage: "app", text: sourceApp)
        }

        ArchiveModeBadge(systemImage: "number", text: "\(row.numberOfCopies)")

        if row.isPinned, let pin = row.pin {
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
  }
}

private struct ArchiveModeBadge: View {
  let systemImage: String
  let text: String

  var body: some View {
    Label(text, systemImage: systemImage)
      .font(.caption2)
      .foregroundStyle(.secondary)
      .padding(.horizontal, 6)
      .padding(.vertical, 3)
      .background(.quaternary.opacity(0.8), in: Capsule())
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
        .foregroundStyle(.secondary)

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
    .background(ravenPalette?.field ?? Color(nsColor: .controlBackgroundColor))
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
      .background(ravenPalette?.field ?? Color(nsColor: .controlBackgroundColor))

      ZStack {
        if viewModel.isLoadingPreview {
          ArchiveModeLoadingView(title: "Loading selected item…")
        } else if let error = viewModel.previewError {
          ArchiveModeEmptyView(title: "Preview unavailable", message: error, systemImage: "exclamationmark.triangle")
        } else if let item = viewModel.selectedItem {
          PreviewItemView(item: item, searchQuery: viewModel.query)
            .padding(16)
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

  var body: some View {
    VStack(spacing: 12) {
      ProgressView()
      Text(title)
        .font(.callout)
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

private struct ArchiveModeEmptyView: View {
  let title: String
  let message: String
  var systemImage = "tray"

  var body: some View {
    VStack(spacing: 10) {
      Image(systemName: systemImage)
        .font(.system(size: 34, weight: .regular))
        .foregroundStyle(.tertiary)
      Text(title)
        .font(.headline)
      Text(message)
        .font(.callout)
        .foregroundStyle(.secondary)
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
