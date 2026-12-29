const INSTALL_SCRIPT = `#!/usr/bin/env bash
set -euo pipefail

# Lancet installer — https://lancet.dev
# Builds Lancet from source on macOS 15+ (Apple Silicon) using Blood.

if [ "$(uname -s)" != "Darwin" ]; then
  echo "lancet: macOS 15+ (Apple Silicon) is required." >&2
  exit 1
fi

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
echo "Lancet installed! Try: lancet help"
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

    if (url.pathname === "/github" || url.pathname === "/repo") {
      return Response.redirect("https://github.com/neddes/lancet", 302);
    }

    return env.ASSETS.fetch(request);
  },
};
