import Accessibility
import Defaults
import SwiftUI

struct IgnoreRegexpsSettingsView: View {
  @Default(.ignoreRegexp) private var ignoredRegexps

  @FocusState private var focus: Int?
  @State private var selection: Int?

  var body: some View {
    let invalidPatterns = IgnoredRegexps.shared.invalidSavedPatterns

    VStack(alignment: .leading) {
      List(selection: $selection) {
        ForEach(ignoredRegexps.indices, id: \.self) { index in
          let regexp = ignoredRegexps[index]
          IgnoreRegexpRow(
            pattern: regexp,
            isInvalid: invalidPatterns.contains(regexp),
            index: index,
            focus: $focus,
            submit: { Self.commit($0, at: index, replacing: regexp) }
          )
          .id(regexp)
          .tag(index)
        }
      }
      .maccySettingsListSurface()
      .onDeleteCommand {
        removeSelection()
      }

      ControlGroup {
        Button("", systemImage: "plus") {
          let index = ignoredRegexps.endIndex
          ignoredRegexps.append("^[a-zA-Z0-9]{50}$")
          focus = index
        }
        .accessibilityLabel(Text(.init("IgnoredRegexpAdd", defaultValue: "Add rule", table: "IgnoreSettings")))

        Button("", systemImage: "minus") {
          removeSelection()
        }
        .accessibilityLabel(Text(.init("IgnoredRegexpRemove", defaultValue: "Remove rule", table: "IgnoreSettings")))
      }
      .frame(width: 50)
      .settingHelp(
        Text("RegexpTab", tableName: "IgnoreSettings"),
        Text("Ignore copied text that matches any saved pattern. Use + to add or − to remove a rule. Press Return to save a valid edit; an invalid edit does not replace the saved rule.")
      )

      Text("IgnoredRegexpsDescription", tableName: "IgnoreSettings")
        .fixedSize(horizontal: false, vertical: true)
        .maccySettingsMutedText()
        .controlSize(.small)
    }
    .padding()
    .maccySettingsSectionBackground(inset: 4)
  }

  static func commit(_ draft: String, at index: Int, replacing pattern: String) -> IgnoredRegexps.ValidationError? {
    var patterns = Defaults[.ignoreRegexp]
    guard patterns.indices.contains(index), patterns[index] == pattern else { return nil }
    if let error = IgnoredRegexps.validationError(for: draft) { return error }
    guard draft != pattern else { return nil }

    patterns[index] = draft
    Defaults[.ignoreRegexp] = patterns
    return nil
  }

  private func removeSelection() {
    guard let selection, ignoredRegexps.indices.contains(selection) else { return }

    self.selection = nil
    focus = nil
    ignoredRegexps.remove(at: selection)
  }
}

private struct IgnoreRegexpRow: View {
  let isInvalid: Bool
  let index: Int
  let focus: FocusState<Int?>.Binding
  let submit: (String) -> IgnoredRegexps.ValidationError?

  @Environment(\.locale) private var locale
  @State private var draft: String
  @State private var error: IgnoredRegexps.ValidationError?

  init(
    pattern: String,
    isInvalid: Bool,
    index: Int,
    focus: FocusState<Int?>.Binding,
    submit: @escaping (String) -> IgnoredRegexps.ValidationError?
  ) {
    _draft = State(initialValue: pattern)
    self.isInvalid = isInvalid
    self.index = index
    self.focus = focus
    self.submit = submit
  }

  var body: some View {
    VStack(alignment: .leading) {
      TextField("", text: $draft)
        .focused(focus, equals: index)
        .accessibilityLabel(Text(.init(
          "IgnoredRegexpLabel", defaultValue: "Ignore regular expression", table: "IgnoreSettings"
        )))
        .accessibilityHint(Text(feedback ?? .init(
          "IgnoredRegexpSubmitHint", defaultValue: "Press Return to save the rule.", table: "IgnoreSettings"
        )))
        .onSubmit {
          error = submit(draft)
          if error != nil, let feedback {
            AccessibilityNotification.Announcement(String(localized: feedback)).post()
          }
        }
        .onChange(of: draft) { _, value in
          error = IgnoredRegexps.validationError(for: value)
        }

      if let feedback {
        Text(feedback)
          .font(.caption)
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private var feedback: LocalizedStringResource? {
    switch error {
    case .empty:
      return .init(
        "IgnoredRegexpEmptyError",
        defaultValue: "Enter a regular expression. Your changes weren’t saved.",
        table: "IgnoreSettings",
        locale: locale
      )
    case .invalidSyntax:
      return .init(
        "IgnoredRegexpSyntaxError",
        defaultValue: "Invalid regular expression. Your changes weren’t saved.",
        table: "IgnoreSettings",
        locale: locale
      )
    case nil:
      guard isInvalid else { return nil }
      return .init(
        "IgnoredRegexpInvalidSavedRule",
        defaultValue: "This saved rule is invalid and has no effect. Other valid rules still apply.",
        table: "IgnoreSettings",
        locale: locale
      )
    }
  }
}

#Preview {
  IgnoreRegexpsSettingsView()
    .environment(\.locale, .init(identifier: "en"))
}
