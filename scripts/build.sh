#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

export PATH="$HOME/.blood/bin:$PATH"
if ! command -v blood >/dev/null 2>&1; then
  echo "lancet: 'blood' compiler not found in PATH ($HOME/.blood/bin)" >&2
  exit 1
fi

RELEASE_FLAGS="--opt 3"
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

DB="$ROOT/.blood/store"
mkdir -p "$ROOT/.blood" "$ROOT/build"

# Evict cached FFI ObjC objects whenever macos/*.m or macos/*.h change
C_STAMP="$DB/objs/.c-stamp"
if [ -d "$DB/objs" ]; then
  if [ ! -f "$C_STAMP" ] || [ -n "$(find "$ROOT/macos" -type f \( -name '*.m' -o -name '*.c' -o -name '*.h' \) -newer "$C_STAMP" -print -quit 2>/dev/null)" ]; then
    rm -f "$DB/objs/"c*.o
  fi
fi

if [ "$SKIP_TESTS" != "1" ]; then
  echo "==> Running Blood unit tests..."
  blood --db "$DB" test
  echo "==> Checking & linting Blood sources..."
  blood --db "$DB" check
  blood --db "$DB" lint
fi

STAGE_BIN="$ROOT/build/lancet.stage"
echo "==> Building Lancet native macOS binary ($RELEASE_FLAGS)..."
# shellcheck disable=SC2086
blood --db "$DB" build lancet.main $RELEASE_FLAGS -o "$STAGE_BIN"
if [ -d "$DB/objs" ]; then touch "$C_STAMP"; fi

APP="$ROOT/build/Lancet.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
mv -f "$STAGE_BIN" "$APP/Contents/MacOS/lancet"
rm -f "$STAGE_BIN.publish.lock" "$APP/Contents/MacOS/lancet.publish.lock"

# Generate sleek Lancet AppIcon.icns if iconutil & python3/CoreGraphics are available
if [ ! -f "$ROOT/build/AppIcon.icns" ]; then
  python3 - <<'PY' "$ROOT/build"
import os, subprocess, sys
out_dir = sys.argv[1]
iconset = os.path.join(out_dir, "AppIcon.iconset")
os.makedirs(iconset, exist_ok=True)
swift_code = r'''
import Cocoa
let outDir = CommandLine.arguments[1]
let sizes: [(String, CGFloat)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]
for (name, px) in sizes {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(px), pixelsHigh: Int(px),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .calibratedRGB, bytesPerRow: Int(px)*4, bitsPerPixel: 32)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let r = NSRect(x: 0, y: 0, width: px, height: px)
    let inset = px * 0.08
    let squircle = NSBezierPath(roundedRect: r.insetBy(dx: inset, dy: inset), xRadius: px * 0.21, yRadius: px * 0.21)
    let grad = NSGradient(colors: [
        NSColor(srgbRed: 0.96, green: 0.22, blue: 0.24, alpha: 1.0),
        NSColor(srgbRed: 0.68, green: 0.06, blue: 0.16, alpha: 1.0)
    ])!
    grad.draw(in: squircle, angle: -90)
    NSColor(white: 1.0, alpha: 0.25).setStroke()
    squircle.lineWidth = max(1, px * 0.015)
    squircle.stroke()
    // Crisp viewfinder brackets + center lens
    let vf = NSBezierPath()
    vf.lineWidth = max(1.5, px * 0.065)
    vf.lineCapStyle = .round
    vf.lineJoinStyle = .round
    let a = px * 0.27, b = px * 0.73, c = px * 0.39, d = px * 0.61
    // TL
    vf.move(to: NSPoint(x: a, y: d)); vf.line(to: NSPoint(x: a, y: b)); vf.line(to: NSPoint(x: c, y: b))
    // TR
    vf.move(to: NSPoint(x: d, y: b)); vf.line(to: NSPoint(x: b, y: b)); vf.line(to: NSPoint(x: b, y: d))
    // BR
    vf.move(to: NSPoint(x: b, y: c)); vf.line(to: NSPoint(x: b, y: a)); vf.line(to: NSPoint(x: d, y: a))
    // BL
    vf.move(to: NSPoint(x: c, y: a)); vf.line(to: NSPoint(x: a, y: a)); vf.line(to: NSPoint(x: a, y: c))
    NSColor.white.setStroke()
    vf.stroke()
    let lens = NSBezierPath(ovalIn: NSRect(x: px * 0.38, y: px * 0.38, width: px * 0.24, height: px * 0.24))
    NSColor.white.setFill()
    lens.fill()
    NSGraphicsContext.restoreGraphicsState()
    if let png = rep.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: outDir + "/" + name))
    }
}
'''
swift_file = os.path.join(out_dir, "_gen_icon.swift")
with open(swift_file, "w") as f:
    f.write(swift_code)
subprocess.run(["swift", swift_file, iconset], check=False)
subprocess.run(["iconutil", "-c", "icns", iconset, "-o", os.path.join(out_dir, "AppIcon.icns")], check=False)
PY
fi

if [ -f "$ROOT/build/AppIcon.icns" ]; then
  cp "$ROOT/build/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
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
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSScreenCaptureUsageDescription</key><string>Lancet captures screenshots of your displays and windows locally on your Mac.</string>
</dict>
</plist>
PLIST

plutil -lint -s "$APP/Contents/Info.plist"
# A stable identity keeps the Screen Recording permission across rebuilds.
# Set LANCET_SIGN_ID, or put the identity in .signing-identity (gitignored).
SIGN_ID="${LANCET_SIGN_ID:-$(cat "$ROOT/.signing-identity" 2>/dev/null || true)}"
codesign --force --deep --sign "${SIGN_ID:--}" "$APP"
mkdir -p "$HOME/bin"
ln -sfn "$APP/Contents/MacOS/lancet" "$HOME/bin/lancet"
echo "==> Built $APP (CLI linked at $HOME/bin/lancet)"

if [ "$INSTALL_APP" = "1" ]; then
  rm -rf "/Applications/Lancet.app"
  cp -R "$APP" "/Applications/Lancet.app"
  echo "==> Installed to /Applications/Lancet.app"
fi

if [ "$RUN_APP" = "1" ]; then
  pkill -x lancet 2>/dev/null || true
  open "$APP"
  echo "==> Launched Lancet.app"
fi
