#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
  echo "Usage: $0 <path-to-Osmium.app> <output-pkg-path> [version]" >&2
  exit 2
fi

APP_PATH="$1"
OUTPUT_PKG="$2"
VERSION="${3:-}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MAC_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"

LOGINWINDOW_PLIST="${SCRIPT_DIR}/com.osmium.osmiumMac.loginwindow.plist"
AQUA_PLIST="${SCRIPT_DIR}/com.osmium.osmiumMac.agent.plist"
SCRIPTS_SRC="${SCRIPT_DIR}/scripts"

if [ ! -d "$APP_PATH" ]; then
  echo "Error: app bundle not found: $APP_PATH" >&2
  exit 1
fi

if ! command -v pkgbuild >/dev/null 2>&1; then
  echo "Error: pkgbuild not found (must run on macOS)" >&2
  exit 1
fi

if [ -z "$VERSION" ]; then
  INFO_PLIST="${APP_PATH}/Contents/Info.plist"
  if [ -f "$INFO_PLIST" ] && [ -x /usr/libexec/PlistBuddy ]; then
    VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INFO_PLIST" 2>/dev/null || true)"
  fi
fi

if [ -z "$VERSION" ] && [ -f "${MAC_DIR}/pubspec.yaml" ]; then
  VERSION="$(awk '$1 == "version:" {print $2; exit}' "${MAC_DIR}/pubspec.yaml")"
fi

if [ -z "$VERSION" ]; then
  echo "Error: could not determine package version" >&2
  exit 1
fi

# pkgbuild compares dotted numeric components; normalize pubspec "x.y.z+build" to "x.y.z.build".
PKG_VERSION="${VERSION//+/.}"

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/osmium-pkg.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT

STAGE_ROOT="${WORK_DIR}/root"
STAGE_SCRIPTS="${WORK_DIR}/scripts"
COMPONENT_PLIST="${WORK_DIR}/components.plist"

mkdir -p "${STAGE_ROOT}/Applications" "${STAGE_ROOT}/Library/LaunchAgents" "$STAGE_SCRIPTS"
ditto "$APP_PATH" "${STAGE_ROOT}/Applications/Osmium.app"

install -m 644 "$LOGINWINDOW_PLIST" "${STAGE_ROOT}/Library/LaunchAgents/com.osmium.osmiumMac.loginwindow.plist"
install -m 644 "$AQUA_PLIST" "${STAGE_ROOT}/Library/LaunchAgents/com.osmium.osmiumMac.agent.plist"

install -m 755 "${SCRIPTS_SRC}/preinstall" "${STAGE_SCRIPTS}/preinstall"
install -m 755 "${SCRIPTS_SRC}/postinstall" "${STAGE_SCRIPTS}/postinstall"

# Disable bundle relocation so Osmium.app always installs to /Applications/Osmium.app,
# matching the ProgramArguments paths in /Library/LaunchAgents/*.plist.
pkgbuild --analyze --root "$STAGE_ROOT" "$COMPONENT_PLIST" >/dev/null
idx=0
while /usr/libexec/PlistBuddy -c "Print :${idx}:RootRelativeBundlePath" "$COMPONENT_PLIST" >/dev/null 2>&1; do
  /usr/libexec/PlistBuddy -c "Set :${idx}:BundleIsRelocatable false" "$COMPONENT_PLIST"
  idx=$((idx + 1))
done

mkdir -p "$(dirname "$OUTPUT_PKG")"

PKGBUILD_ARGS=(
  --root "$STAGE_ROOT"
  --component-plist "$COMPONENT_PLIST"
  --scripts "$STAGE_SCRIPTS"
  --identifier "com.osmium.osmiumMac.pkg"
  --version "$PKG_VERSION"
  --install-location "/"
)

if [ -n "${MACOS_INSTALLER_SIGN_IDENTITY:-}" ]; then
  PKGBUILD_ARGS+=(--sign "$MACOS_INSTALLER_SIGN_IDENTITY")
fi

pkgbuild "${PKGBUILD_ARGS[@]}" "$OUTPUT_PKG"

PAYLOAD="$(pkgutil --payload-files "$OUTPUT_PKG")"
for expected in \
  "Applications/Osmium.app" \
  "Library/LaunchAgents/com.osmium.osmiumMac.loginwindow.plist" \
  "Library/LaunchAgents/com.osmium.osmiumMac.agent.plist"; do
  if ! printf '%s\n' "$PAYLOAD" | grep -Fq "$expected"; then
    echo "Error: expected payload entry missing from ${OUTPUT_PKG}: ${expected}" >&2
    exit 1
  fi
done

echo "Built macOS installer package: ${OUTPUT_PKG} (version ${VERSION})"
