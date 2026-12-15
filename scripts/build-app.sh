#!/usr/bin/env bash
# Generates the Xcode project and builds Reflex.app (macOS only).
#
#   scripts/build-app.sh [Debug|Release]
#
# Signing comes from the environment (never from the repo):
#   REFLEX_CODE_SIGN_IDENTITY   e.g. "Apple Development: Jane Doe (ABCDE12345)" or a SHA-1
#   REFLEX_DEVELOPMENT_TEAM     Team ID (needed for Apple-issued identities)
#   REFLEX_SIGNING_KEYCHAIN     optional keychain path (dedicated signing keychain, see Atd SIGNING.md)
# Without an identity the build is ad hoc and TCC grants do not survive a rebuild.
set -euo pipefail
cd "$(dirname "$0")/.."
config="${1:-Debug}"
command -v xcodegen >/dev/null || { echo "xcodegen missing: brew install xcodegen" >&2; exit 1; }
xcodegen generate --quiet
args=(-project Reflex.xcodeproj -scheme Reflex -configuration "$config" -derivedDataPath build/DerivedData
      -destination "platform=macOS,arch=arm64")
[ -n "${REFLEX_CODE_SIGN_IDENTITY:-}" ] && args+=("REFLEX_CODE_SIGN_IDENTITY=$REFLEX_CODE_SIGN_IDENTITY")
[ -n "${REFLEX_DEVELOPMENT_TEAM:-}" ] && args+=("REFLEX_DEVELOPMENT_TEAM=$REFLEX_DEVELOPMENT_TEAM")
[ -n "${REFLEX_SIGNING_KEYCHAIN:-}" ] && args+=("REFLEX_SIGNING_KEYCHAIN=$REFLEX_SIGNING_KEYCHAIN")
xcodebuild "${args[@]}" build
app="build/DerivedData/Build/Products/$config/Reflex.app"
echo "built $app"
codesign -dv --verbose=2 "$app" 2>&1 | grep -E "Identifier|Authority|TeamIdentifier|Signature" || true
ls -l "$app/Contents/MacOS/"
