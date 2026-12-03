#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUTPUT_DIR="${OUTPUT_DIR:-$REPO_ROOT/build/release}"
RELEASE_ID="2.7.0-ravenclip.1"
ARCHIVE_PATH="$OUTPUT_DIR/RavenClip-$RELEASE_ID.xcarchive"
ARTIFACT_NAME="RavenClip-$RELEASE_ID.zip"
ARTIFACT_PATH="$OUTPUT_DIR/$ARTIFACT_NAME"
CHECKSUM_PATH="$ARTIFACT_PATH.sha256"
"$REPO_ROOT/scripts/verify-fork-release-config.sh"

mkdir -p "$OUTPUT_DIR"
for path in "$ARCHIVE_PATH" "$ARTIFACT_PATH" "$CHECKSUM_PATH"; do
  [[ ! -e "$path" && ! -L "$path" ]] || { printf 'output already exists: %s\n' "$path" >&2; exit 1; }
done
VERIFY_DIR="$(mktemp -d "$OUTPUT_DIR/.package-verification.XXXXXX")"
trap 'rm -rf -- "$VERIFY_DIR"' EXIT

xcodebuild archive \
  -project "$REPO_ROOT/Maccy.xcodeproj" \
  -scheme Maccy \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -archivePath "$ARCHIVE_PATH"

APP_PATH="$ARCHIVE_PATH/Products/Applications/RavenClip.app"
[[ -d "$APP_PATH" ]] || { printf 'missing archived app: %s\n' "$APP_PATH" >&2; exit 1; }

[[ "$(plutil -extract CFBundleShortVersionString raw -o - "$APP_PATH/Contents/Info.plist")" == "2.7.0" ]]
[[ "$(plutil -extract CFBundleVersion raw -o - "$APP_PATH/Contents/Info.plist")" == "69" ]]
[[ "$(plutil -extract MaccyForkReleaseIdentifier raw -o - "$APP_PATH/Contents/Info.plist")" == "$RELEASE_ID" ]]
[[ "$(plutil -extract CFBundleIdentifier raw -o - "$APP_PATH/Contents/Info.plist")" == "org.p0deje.Maccy" ]]
[[ "$(plutil -extract CFBundleDisplayName raw -o - "$APP_PATH/Contents/Info.plist")" == "RavenClip" ]]
[[ ! -e "$APP_PATH/Contents/Frameworks/Sparkle.framework" ]]
! plutil -p "$APP_PATH/Contents/Info.plist" | grep -q 'SUFeedURL'
codesign --verify --deep --strict --verbose=2 "$APP_PATH"

ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$ARTIFACT_PATH"
ditto -x -k "$ARTIFACT_PATH" "$VERIFY_DIR"
codesign --verify --deep --strict --verbose=2 "$VERIFY_DIR/RavenClip.app"

(
  cd "$OUTPUT_DIR"
  shasum -a 256 "$ARTIFACT_NAME" > "$ARTIFACT_NAME.sha256"
)

printf 'Archive: %s\nArtifact: %s\nChecksum: %s\n' \
  "$ARCHIVE_PATH" "$ARTIFACT_PATH" "$CHECKSUM_PATH"
