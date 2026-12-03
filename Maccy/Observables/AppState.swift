import AppKit
import Defaults
import Foundation
import Settings
import SwiftUI

@Observable
class AppState: Sendable {
  static let shared = AppState(history: History.shared, footer: Footer())

  let multiSelectionEnabled = false

  var appDelegate: AppDelegate?
  var popup: Popup
  var history: History
  var footer: Footer
  var navigator: NavigationManager
  var preview: SlideoutController
  var editingArchivePin: PopupHistoryRow?

  var searchVisible: Bool {
    if !Defaults[.showSearch] { return false }
    switch Defaults[.searchVisibility] {
    case .always: return true
    case .duringSearch: return !history.searchQuery.isEmpty
    }
  }

  var menuIconText: String {
    var title = history.firstUnpinnedItem?.previewText.shortened(to: 100)
      .safeLayoutTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    title.unicodeScalars.removeAll(where: CharacterSet.newlines.contains)
    return title.shortened(to: 20)
  }

  private let about = About()
  private var settingsWindowController: SettingsWindowController?
  private var archiveModeWindowController: NSWindowController?
  @ObservationIgnored private var archivePasteTarget: NSRunningApplication?

  init(history: History, footer: Footer) {
    self.history = history
    self.footer = footer
    popup = Popup()
    let navigation = NavigationManager(history: history, footer: footer)
    navigator = navigation
    history.searchNavigator = navigation
    preview = SlideoutController(
      onContentResize: { contentWidth in
        Defaults[.windowSize].width = contentWidth
      },
      onSlideoutResize: { previewWidth in
        Defaults[.previewWidth] = previewWidth
      })
    preview.contentWidth = Defaults[.windowSize].width
    preview.slideoutWidth = Defaults[.previewWidth]
  }

  @MainActor
  func select(flags modifierFlags: NSEvent.ModifierFlags) {
    guard !history.isAwaitingSearchResults else { return }
    if !navigator.selection.isEmpty {
      if navigator.isMultiSelectInProgress {
        navigator.isManualMultiSelect = false
        history.startPasteStack(selection: &navigator.selection, flags: modifierFlags)
      } else {
        history.select(navigator.selection.first, flags: modifierFlags)
      }
    } else if let item = footer.selectedItem {
      // TODO: Use item.suppressConfirmation, but it's not updated!
      if item.confirmation != nil, Defaults[.suppressClearAlert] == false {
        item.showConfirmation = true
      } else {
        item.action()
      }
    } else if history.searchStatus != .failed {
      Clipboard.shared.copyInMaccy(history.searchQuery)
      history.searchQuery = ""
    }
  }

  @MainActor
  func togglePin() {
    withTransaction(Transaction()) {
      navigator.selection.forEach { _, item in
        history.togglePin(item)
      }
    }
  }

  @MainActor
  func removePasteStack() {
    history.interruptPasteStack()
    navigator.highlightFirst()
  }

  @MainActor
  func deleteSelection() {
    guard let leadItem = navigator.leadHistoryItem else { return }
    let nextUnselectedItem = history.visibleItems.nearest(to: leadItem) { !$0.isSelected }

    withTransaction(Transaction()) {
      navigator.selection.forEach { _, item in
        history.delete(item)
      }
      navigator.select(item: nextUnselectedItem)
    }
  }

  func openAbout() {
    about.openAbout(nil)
  }

  @MainActor
  func openArchiveMode() {
    // The popup is nonactivating; capture the external app before the archive takes focus.
    if let frontmost = NSWorkspace.shared.frontmostApplication,
       frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier {
      archivePasteTarget = frontmost
    } else if archiveModeWindowController?.window?.isVisible != true {
      archivePasteTarget = nil
    }

    if archiveModeWindowController == nil {
      let viewModel = ArchiveModeViewModel(
        pasteTarget: { [weak self] in self?.archivePasteTarget },
        onPinsChanged: { [weak self] rows in self?.history.refreshArchivePins(rows) }
      )
      let hostingController = NSHostingController(rootView: ArchiveModeView(viewModel: viewModel))
      let window = NSWindow(contentViewController: hostingController)
      window.title = "Clipboard Archive"
      window.setContentSize(NSSize(width: 900, height: 560))
      window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
      window.identifier = NSUserInterfaceItemIdentifier("org.p0deje.Maccy.archiveMode")
      ThemeWindows.shared.track(window)
      archiveModeWindowController = NSWindowController(window: window)
    }

    archiveModeWindowController?.showWindow(nil)
    archiveModeWindowController?.window?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  @MainActor
  func openPreferences() { // swiftlint:disable:this function_body_length
    if settingsWindowController == nil {
      var panes: [SettingsPaneConvertible] = [
        Settings.Pane(
          identifier: Settings.PaneIdentifier.general,
          title: NSLocalizedString("Title", tableName: "GeneralSettings", comment: ""),
          toolbarIcon: NSImage.gearshape!
        ) {
          GeneralSettingsPane()
        },
        Settings.Pane(
          identifier: Settings.PaneIdentifier.storage,
          title: NSLocalizedString("Title", tableName: "StorageSettings", comment: ""),
          toolbarIcon: NSImage.externaldrive!
        ) {
          StorageSettingsPane()
        },
        Settings.Pane(
          identifier: Settings.PaneIdentifier.appearance,
          title: NSLocalizedString("Title", tableName: "AppearanceSettings", comment: ""),
          toolbarIcon: NSImage.paintpalette!
        ) {
          AppearanceSettingsPane()
        },
        Settings.Pane(
          identifier: Settings.PaneIdentifier.ignore,
          title: NSLocalizedString("Title", tableName: "IgnoreSettings", comment: ""),
          toolbarIcon: NSImage.nosign!
        ) {
          IgnoreSettingsPane()
        },
        Settings.Pane(
          identifier: Settings.PaneIdentifier.advanced,
          title: NSLocalizedString("Title", tableName: "AdvancedSettings", comment: ""),
          toolbarIcon: NSImage.gearshape2!
        ) {
          AdvancedSettingsPane()
        }
      ]
      if history.activeArchiveStore == nil {
        panes.insert(Settings.Pane(
          identifier: Settings.PaneIdentifier.pins,
          title: NSLocalizedString("Title", tableName: "PinsSettings", comment: ""),
          toolbarIcon: NSImage.pincircle!
        ) {
          PinsSettingsPane().environment(self).modelContainer(Storage.shared.container)
        }, at: 3)
      }
      settingsWindowController = SettingsWindowController(panes: panes)
    }
    if let window = settingsWindowController?.window { ThemeWindows.shared.track(window) }
    settingsWindowController?.show()
    settingsWindowController?.window?.orderFrontRegardless()
  }

  func quit() {
    NSApp.terminate(self)
  }
}
