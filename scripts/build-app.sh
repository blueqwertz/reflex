#!/usr/bin/env bash
# Generates the Xcode project and builds Reflex.app (macOS only).
#
#   scripts/build-app.sh [Debug|Release]
#
# Signing comes from the environment (never from the repo):
#   REFLEX_CODE_SIGN_IDENTITY   e.g. "Apple Development: Jane Doe (ABCDE12345)" or a SHA-1
#   REFLEX_DEVELOPMENT_TEAM     Team ID (needed for Apple-issued identities)
#   REFLEX_SIGNING_KEYCHAIN     optional keychain path (dedicated signing keychain, see Atd SIGNING.md)
# Without REFLEX_CODE_SIGN_IDENTITY the script picks the first "Apple Development" identity in the
# keychain (team from the certificate's OU). Ad hoc builds lose TCC grants (Accessibility, Screen
# Recording) on every rebuild, so they need REFLEX_ALLOW_ADHOC=1.
set -euo pipefail
cd "$(dirname "$0")/.."
config="${1:-Debug}"
if [ -z "${REFLEX_CODE_SIGN_IDENTITY:-}" ]; then
  kc=()
  [ -n "${REFLEX_SIGNING_KEYCHAIN:-}" ] && kc=("$REFLEX_SIGNING_KEYCHAIN")
  sha=$(security find-identity -v -p codesigning ${kc[@]+"${kc[@]}"} 2>/dev/null \
        | awk '/"Apple Development: /{print $2; exit}')
  if [ -n "$sha" ]; then
    REFLEX_CODE_SIGN_IDENTITY="$sha"
    if [ -z "${REFLEX_DEVELOPMENT_TEAM:-}" ]; then
      REFLEX_DEVELOPMENT_TEAM=$(security find-certificate -a -Z -p ${kc[@]+"${kc[@]}"} 2>/dev/null \
        | awk -v s="$sha" '/^SHA-1 hash:/{hit=($3==s)} hit&&/BEGIN CERT/{p=1} p{print} p&&/END CERT/{exit}' \
        | openssl x509 -noout -subject 2>/dev/null | sed -n 's/.*OU *= *\([A-Z0-9]*\).*/\1/p')
    fi
    echo "signing with $sha (team ${REFLEX_DEVELOPMENT_TEAM:-?})"
  elif [ "${REFLEX_ALLOW_ADHOC:-}" != 1 ]; then
    echo "no Apple Development identity found; ad hoc builds lose TCC grants. Set REFLEX_ALLOW_ADHOC=1 to build anyway." >&2
    exit 1
  fi
fi
command -v xcodegen >/dev/null || { echo "xcodegen missing: brew install xcodegen" >&2; exit 1; }
xcodegen generate --quiet
args=(-project Reflex.xcodeproj -scheme Reflex -configuration "$config" -derivedDataPath build/DerivedData
      -destination "platform=macOS,arch=arm64")
[ -n "${REFLEX_CODE_SIGN_IDENTITY:-}" ] && args+=("REFLEX_CODE_SIGN_IDENTITY=$REFLEX_CODE_SIGN_IDENTITY")
[ -n "${REFLEX_DEVELOPMENT_TEAM:-}" ] && args+=("REFLEX_DEVELOPMENT_TEAM=$REFLEX_DEVELOPMENT_TEAM")
[ -n "${REFLEX_SIGNING_KEYCHAIN:-}" ] && args+=("REFLEX_SIGNING_KEYCHAIN=$REFLEX_SIGNING_KEYCHAIN")
# The commit goes into Info.plist (ReflexGitCommit) and into every task's log entry.
commit=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)
git diff --quiet HEAD 2>/dev/null || commit="$commit-dirty"
args+=("REFLEX_GIT_COMMIT=$commit")
xcodebuild "${args[@]}" build
app="build/DerivedData/Build/Products/$config/Reflex.app"
echo "built $app"
codesign -dv --verbose=2 "$app" 2>&1 | grep -E "Identifier|Authority|TeamIdentifier|Signature" || true
ls -l "$app/Contents/MacOS/"
