<img width="128" src="docs/appearance/ravenclip-icon.svg" alt="RavenClip icon" />

# RavenClip

Keyboard-first clipboard history for macOS 14 and later. Search your local archive, pin frequently used items, and keep recent screenshots handy without adding them to permanent history.

Based on [Maccy](https://maccy.app) by Alex Rodionov, under the [MIT License](LICENSE). RavenClip is an independent fork, not an official Maccy release.

<!-- vim-markdown-toc GFM -->

* [Features](#features)
* [Install](#install)
* [Usage](#usage)
* [Advanced](#advanced)
  * [Ignore Copied Items](#ignore-copied-items)
  * [Ignore Custom Copy Types](#ignore-custom-copy-types)
  * [Speed up Clipboard Check Interval](#speed-up-clipboard-check-interval)
* [FAQ](#faq)
  * [Why doesn't it paste when I select an item in history?](#why-doesnt-it-paste-when-i-select-an-item-in-history)
  * [The RavenClip hotkey is already used by macOS](#the-ravenclip-hotkey-is-already-used-by-macos)
  * [How to restore hidden footer?](#how-to-restore-hidden-footer)
  * [How to ignore copies from Universal Clipboard?](#how-to-ignore-copies-from-universal-clipboard)
  * [What are archive privacy defaults?](#what-are-archive-privacy-defaults)
  * [My keyboard shortcut stopped working in password fields. How do I fix this?](#my-keyboard-shortcut-stopped-working-in-password-fields-how-do-i-fix-this)
* [Translations](#translations)
* [Motivation](#motivation)
* [License](#license)

<!-- vim-markdown-toc -->

## Features

* Lightweight and fast
* Keyboard-first
* Secure and private
* Native UI
* Open source and free

## Install

Install and upgrade manually using [RavenClip GitHub Releases](https://github.com/Roland0206/RavenClip/releases), when available. See [installation and upgrade instructions](docs/fork-installation.md) for checksum verification and the rename from `Maccy.app`.

RavenClip retains the existing bundle identifier `org.p0deje.Maccy` and data paths. Do not run it alongside upstream Maccy: they share app identity. There is no automatic updater. For official Maccy downloads, use [maccy.app](https://maccy.app); Homebrew’s `maccy` cask installs upstream Maccy, not RavenClip.

## Usage

1. <kbd>SHIFT (⇧)</kbd> + <kbd>COMMAND (⌘)</kbd> + <kbd>C</kbd> to popup RavenClip or click on its icon in the menu bar.
2. Type what you want to find.
3. To select the history item you wish to copy, press <kbd>ENTER</kbd>, or click the item, or use <kbd>COMMAND (⌘)</kbd> + `n` shortcut.
4. To choose the history item and paste, press <kbd>OPTION (⌥)</kbd> + <kbd>ENTER</kbd>, or <kbd>OPTION (⌥)</kbd> + <kbd>CLICK</kbd> the item, or use <kbd>OPTION (⌥)</kbd> + `n` shortcut.
5. To choose the history item and paste without formatting, press <kbd>OPTION (⌥)</kbd> + <kbd>SHIFT (⇧)</kbd> + <kbd>ENTER</kbd>, or <kbd>OPTION (⌥)</kbd> + <kbd>SHIFT (⇧)</kbd> + <kbd>CLICK</kbd> the item, or use <kbd>OPTION (⌥)</kbd> + <kbd>SHIFT (⇧)</kbd> + `n` shortcut.
6. To delete the history item, press <kbd>OPTION (⌥)</kbd> + <kbd>DELETE (⌫)</kbd>.
7. To see the full text of the history item, wait a couple of seconds for tooltip.
8. Press <kbd>OPTION (⌥)</kbd> + <kbd>P</kbd> to pin or unpin the selected item. Pins get an available shortcut if one remains.
9. To clear all unpinned items, select _Clear_ in the menu, or press <kbd>OPTION (⌥)</kbd> + <kbd>COMMAND (⌘)</kbd> + <kbd>DELETE (⌫)</kbd>. To clear all items including pinned, select _Clear_ in the menu with  <kbd>OPTION (⌥)</kbd> pressed, or press <kbd>SHIFT (⇧)</kbd> + <kbd>OPTION (⌥)</kbd> + <kbd>COMMAND (⌘)</kbd> + <kbd>DELETE (⌫)</kbd>.
10. To disable RavenClip and ignore new copies, click on the menu icon with <kbd>OPTION (⌥)</kbd> pressed.
11. To ignore only the next copy, click on the menu icon with <kbd>OPTION (⌥)</kbd> + <kbd>SHIFT (⇧)</kbd> pressed.
12. To customize the behavior, check "Preferences…" window, or press <kbd>COMMAND (⌘)</kbd> + <kbd>,</kbd>.

### Edit and reorder pins

With the Archive enabled, select a pin and click **Edit Pin** in the preview toolbar or in the Archive window. You can also right-click a pin in the popup. Change its name, choose a shortcut, or select **None** to keep it pinned without a shortcut. Edits leave the original clipboard formats and contents intact.

Clear the popup search to reorder pins. Drag the handle on a pin, or right-click and choose **Move Pin Up** or **Move Pin Down**. The order is saved in the Archive. With the Archive disabled, use **Settings → Pins** instead.

### Temporary Screenshots

In **Settings → General → Screenshots**, turn on **Keep screenshots for one minute** and choose the folder where macOS saves screenshots. New file-saving screenshots (such as <kbd>⇧⌘4</kbd>) appear in **Temporary Screenshots** above history. Click **Copy**, or press <kbd>⌥⌘S</kbd> in the popup to copy the newest one. The shelf is off by default and does not change the clipboard until you copy. Expiry never deletes the screenshot file or adds it to History.

RavenClip watches only the chosen folder, not its subfolders. Screenshots must carry macOS screenshot metadata and use a supported, enabled image format. App filters can match the macOS capture agent (`com.apple.screencaptureui`), not the app shown in the screenshot.

## Advanced

### Ignore Copied Items

You can tell RavenClip to ignore all copied items:

```sh
defaults write org.p0deje.Maccy ignoreEvents true # default is false
```

This is useful if you have some workflow for copying sensitive data. You can set `ignoreEvents` to true, copy the data and set `ignoreEvents` back to false.

You can also click the menu icon with <kbd>OPTION (⌥)</kbd> pressed. To ignore only the next copy, click with <kbd>OPTION (⌥)</kbd> + <kbd>SHIFT (⇧)</kbd> pressed.

### Ignore Custom Copy Types

By default RavenClip will ignore certain copy types that are considered to be confidential
or temporary. The default list always include the following types:

* `org.nspasteboard.TransientType`
* `org.nspasteboard.ConcealedType`
* `org.nspasteboard.AutoGeneratedType`

Also, default configuration includes the following types but they can be removed
or overwritten:

* `com.agilebits.onepassword`
* `com.typeit4me.clipping`
* `de.petermaurer.TransientPasteboardType`
* `Pasteboard generator type`
* `net.antelle.keeweb`

RavenClip also ignores copies from common password managers by source app by default. You can review or change this list in Preferences -> Ignore -> Applications.

You can add additional custom types using settings.
To find what custom types are used by an application, you can use
free application [Pasteboard-Viewer](https://github.com/sindresorhus/Pasteboard-Viewer).
Simply download the application, open it, copy something from the application you
want to ignore and look for any custom types in the left sidebar. [Here is an example
of using this approach to ignore Adobe InDesign](https://github.com/p0deje/Maccy/issues/125).

### Speed up Clipboard Check Interval

By default, RavenClip checks clipboard every 500 ms, which should be enough for most users. If you want
to speed it up, you can change it with `defaults`:

```sh
defaults write org.p0deje.Maccy clipboardCheckInterval 0.1 # 100 ms
```

## FAQ

### Why doesn't it paste when I select an item in history?

1. Make sure you have "Paste automatically" enabled in Preferences.
2. Make sure RavenClip is enabled in **System Settings → Privacy & Security → Accessibility**. After upgrading, macOS may still show the old Maccy label.

### The RavenClip hotkey is already used by macOS

1. Open System settings -> Keyboard -> Keyboard Shortcuts.
2. Find where that hotkey is used. For example, "Convert text to simplified Chinese" is under Services -> Text.
3. Disable that hotkey or remove assigned combination ([screenshot](https://github.com/p0deje/Maccy/assets/576152/446719e6-c3e5-4eb0-95fb-5a811066487f)).
4. Restart RavenClip.
5. Assign hotkey in RavenClip settings.

### How to restore hidden footer?

1. Open RavenClip window.
2. Press <kbd>COMMAND (⌘)</kbd> + <kbd>,</kbd> to open preferences.
3. Enable footer in Appearance section.

If for some reason it doesn't work, run the following command in Terminal.app:

```sh
defaults write org.p0deje.Maccy showFooter 1
```

### How to ignore copies from [Universal Clipboard](https://support.apple.com/en-us/102430)?

1. Open Preferences -> Ignore -> Pasteboard Types.
2. Add `com.apple.is-remote-clipboard`.

### What are archive privacy defaults?

See [Archive privacy defaults](docs/archive-privacy.md) for retention defaults, ignored item coverage, OCR opt-in, and secure-delete limits.

### My keyboard shortcut stopped working in password fields. How do I fix this?

If your shortcut produces a character (like `Option+C` → "ç"), macOS security may block it in password fields. Use [Karabiner-Elements](https://karabiner-elements.pqrs.org/) to remap your shortcut to a different combination like `Cmd+Shift+C`. [See detailed solution](docs/keyboard-shortcut-password-fields.md).

## Translations

The translations are hosted in [Weblate](https://hosted.weblate.org/engage/maccy/).
You can use it to suggest changes in translations and localize the application to a new language.

[![Translation status](https://hosted.weblate.org/widget/maccy/multi-auto.svg)](https://hosted.weblate.org/engage/maccy/)

## Motivation

There are dozens of similar applications out there, so why build another?
Over the past years since I moved from Linux to macOS, I struggled to find
a clipboard manager that is as free and simple as [Parcellite](http://parcellite.sourceforge.net),
but I couldn't. So I've decided to build one.

Also, I wanted to learn Swift and get acquainted with macOS application development.


## License

[MIT](./LICENSE)
