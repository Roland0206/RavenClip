#!/bin/bash
# Builds only a standalone renderer; never starts either application.
set -euo pipefail
export LC_ALL=C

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
raven_themes=("$raven_core/Resources/ReviewThemes/"*.json)
cp "${raven_themes[@]}" "$work/"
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

# Do not link Maccy's app state, Defaults, or history. Keep the preset cases
# and raw values from production; the standalone fixture never uses persistence.
maccy_content="$maccy_root/Maccy/Views/ContentView.swift"
{
    printf 'import SwiftUI\n\nenum MaccyTheme: String {\n'
    extract_declaration '^enum MaccyTheme:' "$maccy_content" | grep '^  case '
    printf '}\n'
    extract_declaration '^struct RavenAppearancePalette ' "$maccy_content"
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

enum Popup {
SWIFT
    awk '
        /^  static let (horizontalPadding|cornerRadius|itemHeight):/ { copying = 1; count += 1 }
        copying { print }
        /^  static let / && $0 !~ /\{[[:space:]]*$/ { copying = 0 }
        /^  }[[:space:]]*$/ { copying = 0 }
        END { if (count != 3 || copying) exit 1 }
    ' "$maccy_root/Maccy/Observables/Popup.swift" || { printf 'Missing popup dimensions\n' >&2; exit 1; }
    printf '}\n'
} > "$work/MaccyFixtureSupport.swift"

# Keep the private production status surface in the same file as its fixture.
{
    cat "$here/RenderComparison.swift"
    printf '\n'
    extract_declaration '^private final class StatusSurface:' "$raven_mac/TransientStatusOverlayController.swift"
} > "$work/RenderComparison.swift"

swiftc -I "$work" -L "$work" -lRavenVoiceCore -Xlinker -rpath -Xlinker "$work" \
    "$raven_mac/RavenUITheme.swift" "$raven_mac/OverlayActions.swift" \
    "$maccy_root/Maccy/Views/SearchFieldView.swift" "$work/MaccyFixtureSupport.swift" \
    "$work/RenderComparison.swift" -o "$work/render-comparison"
"$work/render-comparison" "$output"

# Working-tree files are not identified by HEAD alone.
source_digest() {
    for input in "$@"; do shasum -a 256 < "$input"; done | shasum -a 256 | cut -d ' ' -f 1
}
printf 'RavenVoice sources SHA-256: %s\n' "$(source_digest \
    "${raven_themes[@]}" \
    "$raven_core/ReviewWindowTheme.swift" "$raven_core/RavenUITheme.swift" "$raven_core/AppSettings.swift" \
    "$raven_mac/RavenUITheme.swift" "$raven_mac/OverlayActions.swift" "$raven_mac/TransientStatusOverlayController.swift")"
printf 'Maccy sources SHA-256: %s\n' "$(source_digest \
    "$maccy_root/Maccy/Views/ContentView.swift" "$maccy_root/Maccy/Views/SearchFieldView.swift" \
    "$maccy_root/Maccy/Views/ListItemView.swift" "$maccy_root/Maccy/Observables/Popup.swift" \
    "$maccy_root/Maccy/Observables/History.swift")"
