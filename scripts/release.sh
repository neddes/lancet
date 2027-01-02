#!/usr/bin/env bash
set -euo pipefail

# Packages a signed macOS Apple Silicon release of Lancet (.zip, .dmg, SHA256SUMS.txt)
# and updates Casks/lancet.rb so Homebrew users can install/upgrade with:
#   brew install --cask neddes/lancet/lancet
#   brew upgrade --cask lancet

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="${1:-$(sed -n 's/^[[:space:]]*version:[[:space:]]*"\([^"]*\)".*/\1/p' package.blood | head -n1)}"
if [ -z "$VERSION" ]; then
  echo "release.sh: could not determine version" >&2
  exit 1
fi

TAG="v$VERSION"
DIST="$ROOT/build/dist"
rm -rf "$DIST"
mkdir -p "$DIST"

# Prefer Developer ID Application for public distribution; fall back to build.sh's default.
DEV_ID="${LANCET_RELEASE_SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null | awk '/Developer ID Application:/ { print $2; exit }' || true)}"

echo "==> Building Lancet $TAG..."
"$ROOT/scripts/build.sh"

# Sign an isolated copy so build/Lancet.app keeps your local .signing-identity for TCC.
APP="$DIST/Lancet.app"
cp -R "$ROOT/build/Lancet.app" "$APP"
if [ -n "$DEV_ID" ]; then
  echo "==> Signing $APP with Developer ID ($DEV_ID)..."
  codesign --force --deep --options runtime --timestamp --sign "$DEV_ID" "$APP"
  codesign --verify --deep --strict "$APP"
fi

ZIP_VER="$DIST/Lancet-$TAG-macos-arm64.zip"
ZIP_LATEST="$DIST/Lancet-macos-arm64.zip"
DMG_VER="$DIST/Lancet-$TAG-macos-arm64.dmg"
DMG_LATEST="$DIST/Lancet-macos-arm64.dmg"

echo "==> Creating $ZIP_VER..."
ditto -c -k --keepParent "$APP" "$ZIP_VER"
cp "$ZIP_VER" "$ZIP_LATEST"

echo "==> Creating $DMG_VER..."
DMG_STAGE="$DIST/dmg-stage"
rm -rf "$DMG_STAGE"
mkdir -p "$DMG_STAGE"
cp -R "$APP" "$DMG_STAGE/Lancet.app"
ln -s /Applications "$DMG_STAGE/Applications"
hdiutil create -volname "Lancet $VERSION" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_VER" >/dev/null
rm -rf "$DMG_STAGE" "$APP"
cp "$DMG_VER" "$DMG_LATEST"

ZIP_SHA="$(shasum -a 256 "$ZIP_VER" | awk '{print $1}')"
DMG_SHA="$(shasum -a 256 "$DMG_VER" | awk '{print $1}')"

(
  cd "$DIST"
  shasum -a 256 \
    "Lancet-$TAG-macos-arm64.zip" \
    "Lancet-$TAG-macos-arm64.dmg" \
    "Lancet-macos-arm64.zip" \
    "Lancet-macos-arm64.dmg" > SHA256SUMS.txt
)

mkdir -p "$ROOT/Casks"
cat > "$ROOT/Casks/lancet.rb" <<EOF
cask "lancet" do
  version "$VERSION"
  sha256 "$ZIP_SHA"

  url "https://github.com/neddes/lancet/releases/download/v#{version}/Lancet-v#{version}-macos-arm64.zip"
  name "Lancet"
  desc "Fast native macOS screenshot, mockup studio, annotation & CLI engine built in pure Blood"
  homepage "https://lancet.dev"

  depends_on macos: ">= :sequoia"
  depends_on arch: :arm64

  app "Lancet.app"
  binary "#{appdir}/Lancet.app/Contents/MacOS/lancet"

  zap trash: [
    "~/.config/lancet",
  ]
end
EOF

echo "==> Release artifacts ready in $DIST:"
ls -lh "$DIST"
echo "==> Updated Casks/lancet.rb (version $VERSION, sha256 $ZIP_SHA)"
echo "    DMG sha256: $DMG_SHA"
