import SwiftUI

struct SearchFieldView: View {
  var placeholder: LocalizedStringKey
  @Binding var query: String
  var status: SearchStatus = .idle
  var isSearchFocused = false

  @Environment(AppState.self) private var appState
  @Environment(\.ravenAppearancePalette) private var ravenPalette

  var body: some View {
    ZStack {
      if let ravenPalette {
        ThemedSearchFieldBackground(palette: ravenPalette, isFocused: isSearchFocused)
          .frame(height: 23)
      } else {
        RoundedRectangle(cornerRadius: Popup.cornerRadius, style: .continuous)
          .fill(Color.secondary)
          .opacity(0.1)
          .frame(height: 23)
      }

      HStack {
        Image(systemName: "magnifyingglass")
          .frame(width: 11, height: 11)
          .padding(.leading, 5)
          .foregroundColor(ravenPalette?.mutedText)
          .opacity(ravenPalette == nil ? 0.8 : 1)

        TextField(placeholder, text: $query, prompt: ravenPalette.map { palette in
          Text(placeholder).foregroundColor(palette.mutedText)
        })
          .foregroundColor(ravenPalette?.text)
          .disableAutocorrection(true)
          .lineLimit(1)
          .textFieldStyle(.plain)
          .onSubmit {
            appState.select(flags: .currentModifierFlags)
          }

        if !query.isEmpty {
          Button {
            query = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
              .frame(width: 11, height: 11)
              .foregroundColor(ravenPalette?.mutedText)
          }
          .buttonStyle(.plain)
          .opacity(ravenPalette == nil ? 0.9 : 1)

          SearchStatusIndicator(status: status)
            .padding(.trailing, 5)
        }
      }
    }
  }
}

struct ThemedSearchFieldBackground: View {
  let palette: RavenAppearancePalette
  let isFocused: Bool

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    shape.fill(palette.field)
      .overlay {
        shape.strokeBorder(
          palette.searchOutlineColor(isFocused: isFocused),
          lineWidth: palette.searchOutlineWidth(isFocused: isFocused)
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
      }
  }
}

struct SearchStatusIndicator: View {
  let status: SearchStatus

  var body: some View {
    Group {
      switch status {
      case .idle:
        Color.clear
      case .searching:
        ProgressView()
          .controlSize(.mini)
          .accessibilityLabel("Searching")
          .help("Searching")
      case .succeeded:
        statusBadge(systemName: "checkmark", color: .green)
          .accessibilityLabel("Search complete")
          .help("Search complete")
      case .failed:
        statusBadge(systemName: "exclamationmark", color: .red)
          .accessibilityLabel("Search failed")
          .help("Search failed")
      }
    }
    .frame(width: 14, height: 14)
    .transition(.opacity)
    .animation(.easeInOut(duration: 0.15), value: status)
  }

  private func statusBadge(systemName: String, color: Color) -> some View {
    Image(systemName: systemName)
      .font(.system(size: 8, weight: .bold))
      .foregroundStyle(.white)
      .frame(width: 14, height: 14)
      .background(color, in: Circle())
      .shadow(color: .black.opacity(0.2), radius: 0.5, y: 0.5)
  }
}

#Preview {
  return List {
    SearchFieldView(placeholder: "search_placeholder", query: .constant(""))
    SearchFieldView(placeholder: "search_placeholder", query: .constant("search"))
  }
  .frame(width: 300)
  .environment(\.locale, .init(identifier: "en"))
}
