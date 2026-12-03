import Defaults
import SwiftUI

struct IgnorePasteboardTypesSettingsView: View {
  @Default(.ignoredPasteboardTypes) private var ignoredPasteboardTypes

  @FocusState private var focus: String.ID?
  @State private var edit = ""
  @State private var selection = ""

  var body: some View {
    VStack(alignment: .leading) {
      List(selection: $selection) {
        ForEach(ignoredPasteboardTypes.sorted()) { type in
          TextField("", text: Binding(
            get: { type },
            set: {
              guard !$0.isEmpty, type != $0 else { return }
              edit = $0
            })
          )
          .onSubmit {
            remove(type)
            ignoredPasteboardTypes.insert(edit)
          }
          .focused($focus, equals: type)
        }
      }
      .maccySettingsListSurface()
      .onDeleteCommand {
        remove(selection)
      }

      HStack {
        ControlGroup {
          Button("", systemImage: "plus") {
            ignoredPasteboardTypes.insert("xxx.yyy.zzz")
            focus = "xxx.yyy.zzz"
          }
          .accessibilityLabel(Text("Add pasteboard type"))
          Button("", systemImage: "minus") {
            remove(selection)
          }
          .accessibilityLabel(Text("Remove pasteboard type"))
        }
        .frame(width: 50)
        SettingInfoButton(
          title: Text("PasteboardTypesTab", tableName: "IgnoreSettings"),
          explanation: Text("Ignore copies that carry one of these type identifiers. Use + or − to add or remove a type. Press Return after editing an identifier.")
        )

        Spacer()

        Button {
          Defaults.reset(.ignoredPasteboardTypes)
        } label: {
          Text("IgnoredPasteboardTypesReset", tableName: "IgnoreSettings")
        }
        .settingHelp(
          Text("IgnoredPasteboardTypesReset", tableName: "IgnoreSettings"),
          Text("Restore the default list of ignored pasteboard types. This replaces any custom entries.")
        )
      }

      Text("IgnoredPasteboardTypesDescription", tableName: "IgnoreSettings")
        .fixedSize(horizontal: false, vertical: true)
        .maccySettingsMutedText()
        .controlSize(.small)
    }
    .padding()
    .maccySettingsSectionBackground(inset: 4)
  }

  private func remove(_ type: String?) {
    guard let type else { return }

    ignoredPasteboardTypes.remove(type)
  }
}

#Preview {
  IgnorePasteboardTypesSettingsView()
    .environment(\.locale, .init(identifier: "en"))
}
