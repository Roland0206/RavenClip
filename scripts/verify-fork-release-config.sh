#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT_FILE="$REPO_ROOT/Maccy.xcodeproj/project.pbxproj"
INFO_PLIST="$REPO_ROOT/Maccy/Info.plist"
EXPECTED_VERSION="2.7.0"
EXPECTED_BUILD="69"
EXPECTED_RELEASE="2.7.0-ravenclip.1"
EXPECTED_BUNDLE_ID="org.p0deje.Maccy"

fail() {
  printf 'release config error: %s\n' "$1" >&2
  exit 1
}

plutil -lint "$INFO_PLIST" >/dev/null

[[ "$(grep -c "MARKETING_VERSION = $EXPECTED_VERSION;" "$PROJECT_FILE")" -eq 2 ]] ||
  fail "expected Debug and Release MARKETING_VERSION=$EXPECTED_VERSION"
[[ "$(grep -c "CURRENT_PROJECT_VERSION = $EXPECTED_BUILD;" "$PROJECT_FILE")" -eq 2 ]] ||
  fail "expected Debug and Release CURRENT_PROJECT_VERSION=$EXPECTED_BUILD"
[[ "$(grep -c "PRODUCT_BUNDLE_IDENTIFIER = $EXPECTED_BUNDLE_ID;" "$PROJECT_FILE")" -eq 2 ]] ||
  fail "bundle identifier changed"
[[ "$(grep -c 'PRODUCT_NAME = RavenClip;' "$PROJECT_FILE")" -eq 2 ]] ||
  fail "expected Debug and Release PRODUCT_NAME=RavenClip"
[[ "$(plutil -extract MaccyForkReleaseIdentifier raw -o - "$INFO_PLIST")" == "$EXPECTED_RELEASE" ]] ||
  fail "fork release identifier mismatch"

if grep -R -E 'SUFeedURL|import Sparkle|SPUUpdater|SPUStandardUpdaterController|sparkle-project/Sparkle|appcast\.xml' \
  "$REPO_ROOT/Maccy" "$PROJECT_FILE" >/dev/null; then
  fail "updater or upstream appcast reference remains"
fi

[[ ! -e "$REPO_ROOT/Maccy/SoftwareUpdater.swift" ]] || fail "SoftwareUpdater.swift remains"
[[ ! -e "$REPO_ROOT/appcast.xml" ]] || fail "upstream appcast.xml remains"

printf 'Release config valid: %s (%s), build %s, bundle %s; Sparkle disabled.\n' \
  "$EXPECTED_RELEASE" "$EXPECTED_VERSION" "$EXPECTED_BUILD" "$EXPECTED_BUNDLE_ID"
