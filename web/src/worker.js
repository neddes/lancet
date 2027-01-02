const INSTALL_SCRIPT = `#!/usr/bin/env bash
set -euo pipefail

# Lancet installer & updater — https://lancet.dev
# Installs or updates Lancet.app on macOS 15+ (Apple Silicon).
# Pass --from-source to compile locally with Blood instead of downloading the release bundle.

if [ "$(uname -s)" != "Darwin" ]; then
  echo "lancet: macOS 15+ (Apple Silicon) is required." >&2
  exit 1
fi

if [ "$(uname -m)" != "arm64" ]; then
  echo "lancet: Apple Silicon (arm64) is required." >&2
  exit 1
fi

FROM_SOURCE=0
for arg in "$@"; do
  if [ "$arg" = "--from-source" ]; then FROM_SOURCE=1; fi
done

if [ "$FROM_SOURCE" = "1" ]; then
  export PATH="$HOME/.blood/bin:$PATH"
  if ! command -v blood >/dev/null 2>&1; then
    echo "lancet: 'blood' compiler not found. Install Blood first: https://blood-lang.org/" >&2
    exit 1
  fi
  DIR="\${LANCET_DIR:-\$HOME/lancet}"
  if [ -d "$DIR/.git" ]; then
    echo "==> Updating $DIR..."
    git -C "$DIR" pull --ff-only
  else
    echo "==> Cloning neddes/lancet into $DIR..."
    git clone https://github.com/neddes/lancet.git "$DIR"
  fi
  "$DIR/scripts/build.sh" --install --run
  echo ""
  echo "Lancet built and installed! Try: lancet help"
  exit 0
fi

RELEASE_BASE="https://github.com/neddes/lancet/releases/latest/download"
ZIP_URL="$RELEASE_BASE/Lancet-macos-arm64.zip"
SUMS_URL="$RELEASE_BASE/SHA256SUMS.txt"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "==> Downloading latest Lancet release..."
curl -fsSL "$ZIP_URL" -o "$TMP/Lancet-macos-arm64.zip"

if curl -fsSL "$SUMS_URL" -o "$TMP/SHA256SUMS.txt" 2>/dev/null; then
  EXPECTED="$(awk '/Lancet-macos-arm64\\.zip$/ { print $1; exit }' "$TMP/SHA256SUMS.txt" || true)"
  if [ -n "$EXPECTED" ]; then
    ACTUAL="$(shasum -a 256 "$TMP/Lancet-macos-arm64.zip" | awk '{print $1}')"
    if [ "$EXPECTED" != "$ACTUAL" ]; then
      echo "lancet: checksum mismatch for Lancet-macos-arm64.zip" >&2
      exit 1
    fi
  fi
fi

echo "==> Extracting Lancet.app..."
ditto -x -k "$TMP/Lancet-macos-arm64.zip" "$TMP/out"
if [ ! -d "$TMP/out/Lancet.app" ]; then
  echo "lancet: archive did not contain Lancet.app" >&2
  exit 1
fi

xattr -dr com.apple.quarantine "$TMP/out/Lancet.app" 2>/dev/null || true

echo "==> Installing to /Applications/Lancet.app..."
pkill -x lancet 2>/dev/null || true
sleep 0.3
rm -rf /Applications/Lancet.app
mv "$TMP/out/Lancet.app" /Applications/Lancet.app

mkdir -p "$HOME/bin"
ln -sfn /Applications/Lancet.app/Contents/MacOS/lancet "$HOME/bin/lancet"

open -a /Applications/Lancet.app
VER="$(/Applications/Lancet.app/Contents/MacOS/lancet --version 2>/dev/null || echo 'lancet')"
echo ""
echo "Installed $VER to /Applications/Lancet.app (CLI linked at ~/bin/lancet)."
echo "Update anytime with: lancet update"
`;

export default {
  async fetch(request, env) {
    const url = new URL(request.url);

    // Canonical apex redirect: www.lancet.dev -> lancet.dev
    if (url.hostname === "www.lancet.dev") {
      url.hostname = "lancet.dev";
      return Response.redirect(url.toString(), 301);
    }

    if (url.pathname === "/install.sh" || url.pathname === "/install") {
      return new Response(INSTALL_SCRIPT, {
        headers: {
          "content-type": "text/plain; charset=utf-8",
          "cache-control": "public, max-age=300",
        },
      });
    }

    if (url.pathname === "/download" || url.pathname === "/dmg") {
      return Response.redirect(
        "https://github.com/neddes/lancet/releases/latest/download/Lancet-macos-arm64.dmg",
        302
      );
    }

    if (url.pathname === "/github" || url.pathname === "/repo") {
      return Response.redirect("https://github.com/neddes/lancet", 302);
    }

    return env.ASSETS.fetch(request);
  },
};
