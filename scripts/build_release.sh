#!/usr/bin/env bash
set -euo pipefail

# Barveil Universal Release Build, Code Signing, and Notarization Script
# Produces a Universal Binary (arm64 + x86_64) Release build of Barveil.app.
#
# Optional Environment Variables for Distribution:
#   SIGNING_IDENTITY   e.g. "Developer ID Application: Your Name (TEAMID)"
#   NOTARY_PROFILE     Keychain profile created via `xcrun notarytool store-credentials`
#   CREATE_DMG         Set to "1" to package a compressed DMG in dist/

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${ROOT_DIR}/build/release"
DERIVED_DATA="${BUILD_DIR}/DerivedData"
DIST_DIR="${ROOT_DIR}/dist"
APP_NAME="Barveil"
BUNDLE_ID="com.barveil.app"
ENTITLEMENTS="${ROOT_DIR}/Resources/Barveil.entitlements"
APP_PATH="${DIST_DIR}/${APP_NAME}.app"
ZIP_PATH="${DIST_DIR}/${APP_NAME}-Universal.zip"
DMG_PATH="${DIST_DIR}/${APP_NAME}-Universal.dmg"

echo "==> [1/5] Preparing project & directories..."
mkdir -p "${BUILD_DIR}" "${DIST_DIR}"

if command -v xcodegen >/dev/null 2>&1; then
    echo "    Regenerating ${APP_NAME}.xcodeproj via XcodeGen..."
    (cd "${ROOT_DIR}" && xcodegen generate)
fi

echo "==> [2/5] Building Release Universal Binary (arm64 + x86_64)..."
XCODEBUILD_ARGS=(
    -project "${ROOT_DIR}/${APP_NAME}.xcodeproj"
    -scheme "${APP_NAME}"
    -configuration Release
    -derivedDataPath "${DERIVED_DATA}"
    ARCHS="arm64 x86_64"
    ONLY_ACTIVE_ARCH=NO
    MACOSX_DEPLOYMENT_TARGET=14.0
    ENABLE_HARDENED_RUNTIME=YES
)

if [[ -z "${SIGNING_IDENTITY:-}" ]]; then
    echo "    SIGNING_IDENTITY not set: building unsigned/ad-hoc local Release bundle."
    XCODEBUILD_ARGS+=(CODE_SIGNING_ALLOWED=NO)
fi

xcodebuild "${XCODEBUILD_ARGS[@]}" clean build

BUILT_APP="${DERIVED_DATA}/Build/Products/Release/${APP_NAME}.app"
if [[ ! -d "${BUILT_APP}" ]]; then
    echo "ERROR: Expected built bundle not found at ${BUILT_APP}" >&2
    exit 1
fi

rm -rf "${APP_PATH}"
cp -R "${BUILT_APP}" "${APP_PATH}"

echo "==> [3/5] Verifying Universal Binary architectures..."
BINARY_PATH="${APP_PATH}/Contents/MacOS/${APP_NAME}"
lipo -info "${BINARY_PATH}"

echo "==> [4/5] Code Signing..."
if [[ -n "${SIGNING_IDENTITY:-}" ]]; then
    echo "    Signing ${APP_PATH} with identity: ${SIGNING_IDENTITY}"
    codesign \
        --force \
        --deep \
        --options runtime \
        --timestamp \
        --entitlements "${ENTITLEMENTS}" \
        --sign "${SIGNING_IDENTITY}" \
        "${APP_PATH}"

    codesign --verify --deep --strict --verbose=2 "${APP_PATH}"
    spctl --assess --type execute --verbose "${APP_PATH}" || true
else
    echo "    Skipping Developer ID signing (export SIGNING_IDENTITY to enable)."
    # Ad-hoc signature template for local verification:
    # codesign --force --deep --entitlements "${ENTITLEMENTS}" --sign - "${APP_PATH}"
fi

echo "==> [5/5] Notarization & Packaging..."
if [[ -n "${SIGNING_IDENTITY:-}" && -n "${NOTARY_PROFILE:-}" ]]; then
    echo "    Archiving ${APP_NAME}.app for Apple notarization..."
    rm -f "${ZIP_PATH}"
    ditto -c -k --keepParent "${APP_PATH}" "${ZIP_PATH}"

    echo "    Submitting to Apple notary service using profile '${NOTARY_PROFILE}'..."
    xcrun notarytool submit "${ZIP_PATH}" \
        --keychain-profile "${NOTARY_PROFILE}" \
        --wait

    echo "    Stapling notarization ticket..."
    xcrun stapler staple "${APP_PATH}"
    xcrun stapler validate "${APP_PATH}"
else
    echo "    Skipping notarization (export both SIGNING_IDENTITY and NOTARY_PROFILE to enable)."
    echo "    Example setup:"
    echo "      xcrun notarytool store-credentials \"BarveilNotary\" --apple-id \"you@example.com\" --team-id \"TEAMID\" --password \"app-specific-password\""
    echo "      SIGNING_IDENTITY=\"Developer ID Application: Your Name (TEAMID)\" NOTARY_PROFILE=\"BarveilNotary\" ./scripts/build_release.sh"
fi

if [[ "${CREATE_DMG:-0}" == "1" ]]; then
    echo "    Creating compressed DMG at ${DMG_PATH}..."
    rm -f "${DMG_PATH}"
    hdiutil create \
        -volname "${APP_NAME}" \
        -srcfolder "${APP_PATH}" \
        -ov \
        -format UDZO \
        "${DMG_PATH}"
fi

echo "==> Done! Release app bundle: ${APP_PATH}"
