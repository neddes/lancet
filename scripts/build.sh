#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

export PATH="$HOME/.blood/bin:$PATH"
if ! command -v blood >/dev/null 2>&1; then
  echo "lancet: 'blood' compiler not found in PATH ($HOME/.blood/bin)" >&2
  exit 1
fi

# Whole-program optimisation for size: a third smaller than --opt 3, and no slower.
RELEASE_FLAGS="--opt s --lto full"
RUN_APP=0
INSTALL_APP=0
SKIP_TESTS=0

while [ $# -gt 0 ]; do
  case "$1" in
    --dev)        RELEASE_FLAGS="--dev"; shift ;;
    --run)        RUN_APP=1; shift ;;
    --install)    INSTALL_APP=1; shift ;;
    --skip-tests) SKIP_TESTS=1; shift ;;
    *)
      echo "usage: scripts/build.sh [--dev] [--skip-tests] [--install] [--run]" >&2
      exit 2
      ;;
  esac
done

# Let Blood select a compatible store when the toolchain changes.
mkdir -p "$ROOT/build"

if [ "$SKIP_TESTS" != "1" ]; then
  echo "==> Running Blood unit tests..."
  blood test
  echo "==> Checking & linting Blood sources..."
  blood check
  blood lint
fi

STAGE_BIN="$ROOT/build/lancet.stage"
echo "==> Building Lancet native macOS binary ($RELEASE_FLAGS)..."
# shellcheck disable=SC2086
blood build lancet.main $RELEASE_FLAGS -o "$STAGE_BIN"

APP="$ROOT/build/Lancet.app"
TARGET_APP="$APP"
if [ "$INSTALL_APP" = "1" ]; then
  TARGET_APP="/Applications/Lancet.app"
fi
OLD_REQ=""
if [ -d "$TARGET_APP" ]; then
  OLD_REQ="$(codesign -dr - "$TARGET_APP" 2>/dev/null | grep '^designated =>' || true)"
fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
mv -f "$STAGE_BIN" "$APP/Contents/MacOS/lancet"
rm -f "$STAGE_BIN.publish.lock" "$APP/Contents/MacOS/lancet.publish.lock"

cp "$ROOT/assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
if [ -d "$ROOT/assets/mockups" ]; then
  cp -R "$ROOT/assets/mockups" "$APP/Contents/Resources/mockups"
fi

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.neddes.lancet</string>
  <key>CFBundleName</key><string>Lancet</string>
  <key>CFBundleDisplayName</key><string>Lancet</string>
  <key>CFBundleExecutable</key><string>lancet</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.2.0</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSScreenCaptureUsageDescription</key><string>Lancet captures screenshots of your displays and windows locally on your Mac.</string>
</dict>
</plist>
PLIST

plutil -lint -s "$APP/Contents/Info.plist"
# A stable identity keeps the Screen Recording permission across rebuilds.
# Order: LANCET_SIGN_ID env, .signing-identity (gitignored), first valid Apple
# Development / Developer ID cert in keychain, or ad-hoc (-) as a last resort.
SIGN_ID="${LANCET_SIGN_ID:-$(cat "$ROOT/.signing-identity" 2>/dev/null | tr -d '[:space:]' || true)}"
if [ -z "$SIGN_ID" ]; then
  SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development:|Developer ID Application:/ { print $2; exit }' || true)"
fi
if [ -z "$SIGN_ID" ]; then
  SIGN_ID="-"
  echo "==> Warning: ad-hoc signing (Screen Recording permission will reset on rebuild; set .signing-identity)" >&2
fi
codesign --force --deep --sign "$SIGN_ID" "$APP"
NEW_REQ="$(codesign -dr - "$APP" 2>/dev/null | grep '^designated =>' || true)"

if [ "$INSTALL_APP" = "1" ]; then
  rm -rf "/Applications/Lancet.app"
  cp -R "$APP" "/Applications/Lancet.app"
  echo "==> Installed to /Applications/Lancet.app"
fi

mkdir -p "$HOME/bin"
ln -sfn "$TARGET_APP/Contents/MacOS/lancet" "$HOME/bin/lancet"
echo "==> Built $APP (CLI linked at $HOME/bin/lancet)"

if [ -n "$OLD_REQ" ] && [ -n "$NEW_REQ" ] && [ "$OLD_REQ" != "$NEW_REQ" ]; then
  echo "==> Signing requirement changed; resetting stale Screen Recording TCC entry..."
  tccutil reset ScreenCapture com.neddes.lancet >/dev/null 2>&1 || true
fi

if [ "$RUN_APP" = "1" ]; then
  pkill -x lancet 2>/dev/null || true
  open "$TARGET_APP"
  echo "==> Launched $TARGET_APP"
fi
