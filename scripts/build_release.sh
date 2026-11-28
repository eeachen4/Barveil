#!/usr/bin/env bash
set -euo pipefail

# Barveil Universal Release Build, Code Signing, Notarization, and DMG Script
# Produces a Universal Binary (arm64 + x86_64) Release build of Barveil.app,
# stapled distribution .zip, optional signed/notarized .dmg, and SHA256SUMS.txt.
#
# Optional Environment Variables for Distribution:
#   SIGNING_IDENTITY   e.g. "Developer ID Application: Your Name (TEAMID)"
#   NOTARY_PROFILE     Keychain profile created via `xcrun notarytool store-credentials`
#   CREATE_DMG         Set to "1" to package a compressed DMG alongside the ZIP in dist/

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${ROOT_DIR}/build/release"
DERIVED_DATA="${BUILD_DIR}/DerivedData"
DIST_DIR="${ROOT_DIR}/dist"
APP_NAME="Barveil"
ENTITLEMENTS="${ROOT_DIR}/Resources/Barveil.entitlements"
APP_PATH="${DIST_DIR}/${APP_NAME}.app"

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
    echo "    SIGNING_IDENTITY not set: building unsigned local Release bundle (ad-hoc signing will follow)."
    XCODEBUILD_ARGS+=(CODE_SIGNING_ALLOWED=NO)
fi

xcodebuild "${XCODEBUILD_ARGS[@]}" clean build

BUILT_APP="${DERIVED_DATA}/Build/Products/Release/${APP_NAME}.app"
if [[ ! -d "${BUILT_APP}" ]]; then
    echo "ERROR: Expected built bundle not found at ${BUILT_APP}" >&2
    exit 1
fi

rm -rf "${APP_PATH}"
ditto "${BUILT_APP}" "${APP_PATH}"

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "${APP_PATH}/Contents/Info.plist")"
ZIP_PATH="${DIST_DIR}/${APP_NAME}-${VERSION}-universal.zip"
DMG_PATH="${DIST_DIR}/${APP_NAME}-${VERSION}-universal.dmg"
SUMS_PATH="${DIST_DIR}/SHA256SUMS.txt"

echo "==> [3/5] Verifying Universal Binary architectures (v${VERSION})..."
BINARY_PATH="${APP_PATH}/Contents/MacOS/${APP_NAME}"
lipo -verify_arch arm64 x86_64 "${BINARY_PATH}"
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
else
    echo "================================================================================" >&2
    echo "WARNING: SIGNING_IDENTITY is not set — falling back to ad-hoc signing." >&2
    echo "         Notarization, Gatekeeper spctl verification, and DMG signing will be" >&2
    echo "         SKIPPED. Do NOT distribute ad-hoc artifacts as an official release." >&2
    echo "================================================================================" >&2
    codesign \
        --force \
        --deep \
        --entitlements "${ENTITLEMENTS}" \
        --sign - \
        "${APP_PATH}"
    codesign --verify --deep --strict "${APP_PATH}"
fi

echo "==> [5/5] Notarization, Verification & Packaging..."
if [[ -n "${SIGNING_IDENTITY:-}" ]]; then
    if [[ -n "${NOTARY_PROFILE:-}" ]]; then
        NOTARY_ZIP="${BUILD_DIR}/${APP_NAME}-${VERSION}-notarize.zip"
        echo "    Archiving ${APP_NAME}.app for Apple notarization..."
        rm -f "${NOTARY_ZIP}"
        ditto -c -k --keepParent "${APP_PATH}" "${NOTARY_ZIP}"

        echo "    Submitting ${APP_NAME}.app to Apple notary service using profile '${NOTARY_PROFILE}'..."
        xcrun notarytool submit "${NOTARY_ZIP}" \
            --keychain-profile "${NOTARY_PROFILE}" \
            --wait
        rm -f "${NOTARY_ZIP}"

        echo "    Stapling notarization ticket to ${APP_PATH}..."
        xcrun stapler staple "${APP_PATH}"
        xcrun stapler validate "${APP_PATH}"
    else
        echo "WARNING: NOTARY_PROFILE is not set; skipping Apple notarization for ${APP_PATH}." >&2
    fi

    echo "    Running Gatekeeper assessment on ${APP_PATH}..."
    spctl --assess --type execute --verbose "${APP_PATH}"
else
    echo "    Skipping notarization and Gatekeeper spctl check in ad-hoc mode."
fi

# Package final distribution ZIP AFTER stapling so the distributed archive contains the stapled ticket.
echo "    Packaging final distribution archive at ${ZIP_PATH}..."
rm -f "${ZIP_PATH}"
ditto -c -k --keepParent "${APP_PATH}" "${ZIP_PATH}"

if [[ "${CREATE_DMG:-0}" == "1" ]]; then
    echo "    Creating compressed DMG at ${DMG_PATH}..."
    STAGING_DIR="${BUILD_DIR}/dmg-staging"
    rm -rf "${STAGING_DIR}" "${DMG_PATH}"
    mkdir -p "${STAGING_DIR}"
    ditto "${APP_PATH}" "${STAGING_DIR}/${APP_NAME}.app"
    ln -s /Applications "${STAGING_DIR}/Applications"

    hdiutil create \
        -volname "${APP_NAME} ${VERSION}" \
        -srcfolder "${STAGING_DIR}" \
        -ov \
        -format UDZO \
        "${DMG_PATH}"

    rm -rf "${STAGING_DIR}"

    if [[ -n "${SIGNING_IDENTITY:-}" ]]; then
        echo "    Signing DMG with identity: ${SIGNING_IDENTITY}"
        codesign \
            --force \
            --timestamp \
            --sign "${SIGNING_IDENTITY}" \
            "${DMG_PATH}"
        codesign --verify --verbose=2 "${DMG_PATH}"

        if [[ -n "${NOTARY_PROFILE:-}" ]]; then
            echo "    Submitting ${DMG_PATH} to Apple notary service..."
            xcrun notarytool submit "${DMG_PATH}" \
                --keychain-profile "${NOTARY_PROFILE}" \
                --wait

            echo "    Stapling notarization ticket to ${DMG_PATH}..."
            xcrun stapler staple "${DMG_PATH}"
            xcrun stapler validate "${DMG_PATH}"
            spctl --assess --type open --context context:primary-signature --verbose "${DMG_PATH}"
        else
            echo "WARNING: NOTARY_PROFILE is not set; skipping DMG notarization and stapling." >&2
        fi
    else
        echo "WARNING: SIGNING_IDENTITY is not set; DMG at ${DMG_PATH} is UNSIGNED and NOT notarized." >&2
    fi
fi

ARTIFACTS=()
if [[ -f "${ZIP_PATH}" ]]; then
    ARTIFACTS+=("$(basename "${ZIP_PATH}")")
fi
if [[ -f "${DMG_PATH}" ]]; then
    ARTIFACTS+=("$(basename "${DMG_PATH}")")
fi

if [[ ${#ARTIFACTS[@]} -gt 0 ]]; then
    (cd "${DIST_DIR}" && shasum -a 256 "${ARTIFACTS[@]}" > "${SUMS_PATH}")
    echo "    Checksums written to ${SUMS_PATH}:"
    cat "${SUMS_PATH}"
fi

echo "==> Done! Release app bundle: ${APP_PATH}"
