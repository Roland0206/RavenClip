#!/bin/bash
# Builds only a standalone renderer; never starts either application.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
raven_root=${1:-/Users/roland/Packages/ravenvoice}
maccy_root=${2:-$repo}
output=${3:-$here/ravenvoice-maccy-comparison.png}
raven_core="$raven_root/swift/Sources/RavenVoiceCore"
raven_mac="$raven_root/swift/Sources/RavenVoice"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Extract independent declarations verbatim. Fail loudly if they move or disappear.
extract_declaration() {
    awk -v start="$1" '
        $0 ~ start { copying = 1 }
        copying { print }
        copying && /^}$/ { found = 1; exit }
        END { if (!found) exit 1 }
    ' "$2" || { printf 'Missing %s in %s\n' "$1" "$2" >&2; return 1; }
}

# Supply SwiftPM's resource accessor and the unused settings model dependencies.
# Compile RavenVoice's palette, resolution logic, and editor sources unchanged.
cp "$raven_core/Resources/ReviewThemes/"*.json "$work/"
{
    extract_declaration '^public enum RavenAppearancePreference:' "$raven_core/AppSettings.swift"
    cat <<'SWIFT'
import Combine
import Foundation

extension Bundle {
    static var module: Bundle { .main }
}

public final class AppSettings: ObservableObject {
    @Published public var reviewWindowTheme = "raven"
    @Published public var ravenAppearance: RavenAppearancePreference = .system
}
SWIFT
} > "$work/StandaloneSupport.swift"
swiftc -emit-library -emit-module -module-name RavenVoiceCore \
    "$work/StandaloneSupport.swift" "$raven_core/ReviewWindowTheme.swift" \
    "$raven_core/RavenUITheme.swift" -o "$work/libRavenVoiceCore.dylib"

# Do not link Maccy's app state, Defaults, or history.
{
    printf 'import SwiftUI\n'
    extract_declaration '^struct RavenAppearancePalette ' "$maccy_root/Maccy/Views/ContentView.swift"
    extract_declaration '^enum SearchStatus:' "$maccy_root/Maccy/Observables/History.swift"
    extract_declaration '^private struct RavenAppearancePaletteKey:' "$maccy_root/Maccy/Views/ContentView.swift"
    extract_declaration '^extension EnvironmentValues ' "$maccy_root/Maccy/Views/ContentView.swift"
    cat <<'SWIFT'

@Observable final class AppState {
    func select(flags: NSEvent.ModifierFlags) {}
}

extension NSEvent.ModifierFlags {
    static var currentModifierFlags: Self { [] }
}

// Popup dimensions from Maccy/Observables/Popup.swift for the fixture.
enum Popup {
    static let horizontalPadding: CGFloat = 5
    static let cornerRadius: CGFloat = if #available(macOS 26.0, *) { 7 } else { 4 }
    static let itemHeight: CGFloat = if #available(macOS 26.0, *) { 24 } else { 22 }
}
SWIFT
} > "$work/MaccyFixtureSupport.swift"

swiftc -I "$work" -L "$work" -lRavenVoiceCore -Xlinker -rpath -Xlinker "$work" \
    "$raven_mac/RavenUITheme.swift" "$raven_mac/OverlayActions.swift" \
    "$maccy_root/Maccy/Views/SearchFieldView.swift" "$work/MaccyFixtureSupport.swift" \
    "$here/RenderComparison.swift" -o "$work/render-comparison"
"$work/render-comparison" "$output"

# Working-tree files are not identified by HEAD alone.
source_digest() {
    for input in "$@"; do shasum -a 256 < "$input"; done | shasum -a 256 | cut -d ' ' -f 1
}
printf 'RavenVoice sources SHA-256: %s\n' "$(source_digest \
    "$raven_core/Resources/ReviewThemes/raven.json" "$raven_core/Resources/ReviewThemes/raven-light.json" \
    "$raven_core/ReviewWindowTheme.swift" "$raven_core/RavenUITheme.swift" "$raven_core/AppSettings.swift" \
    "$raven_mac/RavenUITheme.swift" "$raven_mac/OverlayActions.swift" "$raven_mac/TransientStatusOverlayController.swift")"
printf 'Maccy sources SHA-256: %s\n' "$(source_digest \
    "$maccy_root/Maccy/Views/ContentView.swift" "$maccy_root/Maccy/Views/SearchFieldView.swift" \
    "$maccy_root/Maccy/Views/ListItemView.swift" "$maccy_root/Maccy/Observables/Popup.swift" \
    "$maccy_root/Maccy/Observables/History.swift")"
