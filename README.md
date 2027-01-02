# Lancet

**Screenshots for humans and agents. The image engine is written in pure [Blood](https://blood-lang.org/).**

A native macOS menu-bar app and a command line tool in one 1 MB binary (1.3 MB `.app`). PNG encoding, wallpaper framing and shadows, and the socket behind the CLI are all Blood, with no C image libraries and no Electron.

![The Lancet editor, captured with Lancet](docs/screenshots/01-editor.jpg)

- **For humans:** capture with `⇧⌘1–4`, mark it up, press `Esc`. The image is on your clipboard and the window is gone.
- **For agents:** every capture mode, window listing, text recognition and annotation works from the command line, with `--json` when you want it.

| Menu bar (mock-up) | Quick Actions (`⌘K`) | Annotated from the CLI |
| --- | --- | --- |
| ![Menu bar](docs/screenshots/06-menubar.jpg) | ![Quick Actions](docs/screenshots/02-palette.jpg) | ![Annotated from the command line](docs/screenshots/05-cli-annotated.jpg) |

| Preferences (`⌘,`) | Hotkeys |
| --- | --- |
| ![Preferences](docs/screenshots/03-prefs-general.jpg) | ![Hotkeys](docs/screenshots/04-prefs-hotkeys.jpg) |

## Edit annotations on Mac

Click an annotation to select it. Drag the annotation to move it. Use the bottom bar to change its color, size, or style.

- Drag either end of an arrow or line. Hold Shift to snap to 45° angles. Longer arrows get thicker.
- Drag a corner to resize a spotlight, shape, blur, magnifier, or pasted image.
- Click a label to edit its text. Press Return to finish.
- Hold Option when you start drawing to put a new annotation over an existing one.

The blue handles appear when you click an existing annotation. Click an empty area to hide them.

---

## Benchmarks

Medians on a 13-inch M1 MacBook Pro (16 GB, macOS 27.2.1), `blood build --opt 3`. The release build now uses `--opt s --lto full`, which is a third smaller, writes the same files and stays within 2% on speed. The engines ran 11 times each and the commands 15 times each after one warm-up, on the same input images.

### Blood vs Apple's frameworks

| Work | Blood | Apple | Faster |
| --- | ---: | ---: | ---: |
| PNG encoding, 1780×1360 (`src/png.blood`) | **15.4 ms** | 45.8 ms (`NSBitmapImageRep`), 93.4 ms (ImageIO) | **3.0×** |
| PNG encoding, 5120×2880 | **189.9 ms** | 429.6 ms (`NSBitmapImageRep`), 703.8 ms (ImageIO) | **2.3×** |
| Wallpaper and shadow, 1780×1360 (`src/wallpaper.blood`) | **15.8 ms** | 138.1 ms (AppKit + `NSShadow`) | **8.7×** |
| Wallpaper and shadow, 5120×2880 | **303.3 ms** | 572.2 ms (AppKit + `NSShadow`) | **1.9×** |

"Faster" compares with the quicker Apple encoder. The wallpaper rows use the cached wallpaper. The first framed shot also has to decode it, which takes 146.7 ms at 1780×1360, about the same as AppKit.

### Commands, before and after the Blood rewrite

| Command | Before | After | Faster |
| --- | ---: | ---: | ---: |
| `lancet annotate` with 5 edits on a Retina image | 153.9 ms | **55.9 ms** | **2.8×** |
| `lancet windows --json` | 109.1 ms | **35.8 ms** | **3.0×** |

"After" is with Lancet running in the menu bar, which answers over a Unix socket.

### Small kernels (`lancet bench`)

| Kernel | Average |
| --- | ---: |
| Settings, saved and loaded (`src/settings.blood`) | 1.9 µs |
| Pixel ruler (`src/imaging.blood`) | 6.0 µs |
| PNG or JPEG choice (`src/imaging.blood`) | 99 µs |
| Scroll stitching (`src/imaging.blood`) | 958 µs |
| Pixelate a region (`src/imaging.blood`) | 350 µs |

---

## CLI (for Humans & Coding Agents)

`./scripts/build.sh` links the `lancet` CLI to `~/bin/lancet`. When `Lancet.app` is running in the menu bar, CLI commands automatically route over `~/.config/lancet/lancet.sock` (`0600`):

```sh
# Launch menu-bar app
lancet

# Discover windows as JSON
lancet windows --json

# Capture modes (all support -o/--out, --copy, --open, --json; window and fullscreen also --bg)
lancet fullscreen -o screen.png
lancet area --rect 100,100,800,600 -o region.png
lancet window --app "Safari" --bg wallpaper -o window.png
lancet scrolling --app "Safari" -o fullpage.png

# Headless annotation & editing (no window opens)
lancet annotate input.png \
  --highlight 120,240,420,28 \
  --arrow 580,254,480,254 \
  --text 590,242,"Check latency" \
  --pixelate 80,600,260,36 \
  --measure 420,420 \
  -o annotated.png --json

# Mockup Studio (browsers & devices with size guidance, backgrounds & 3D tilt)
lancet mockup list --json
lancet mockup shot.png --browser safari-light --url lancet.app --bg shots --layout tilt-left -o browser.png --json
lancet mockup app.png --device iphone-18-pro --variant glacier --bg cosmic --tilt 8,-18,4 --aspect 4:3 -o phone.png --json
lancet mockup web.png --device macbook-pro-14 --variant space-black --bg sunset --open

# Local Apple Vision OCR + QR recognition. "boxes" says where each line is, in the points annotate uses
lancet ocr image.png --json
lancet ocr --rect 0,0,800,600 --copy

# Benchmarks & config
lancet bench --json
lancet config get
```

Coordinates are points from the top left, so half the pixels of a Retina picture. A command either does what it says or fails: a mistyped option, a mark outside the picture or a locked screen exits non-zero and says why. With `--json`, errors are JSON too:

```json
{ "ok": false, "error": "invalid --color 'banana' (expected #RRGGBB)" }
```

---

## How it is built

- `package.blood` — Blood package manifest with `Ffi.macos` linking Apple's frameworks.
- `src/png.blood` — Pure Blood fast Retina PNG encoder (`std.compress.deflate` L1 + `std.hash.crc32` + Sub filter + auto 24-bit RGB + 144 DPI `pHYs` + atomic write).
- `src/wallpaper.blood` — Pure Blood lazy `std.hot` wallpaper cache + precomputed X-map aspect-fill + analytical rounded-box SDF elevation shadow + anti-aliased corner compositor.
- `src/ipc.blood` — Pure Blood Unix domain socket daemon (`std.sys.Unix` + `std.sys.Net`) with `0600` permissions and clean standalone fallback.
- `src/imaging.blood` — Pure Blood pixel kernels: smart edge-snapping ruler, auto PNG/JPEG entropy classifier, scroll-stitch overlap matcher, pixelate kernel, and `#RRGGBB` formatter.
- `src/settings.blood` & `src/document.blood` — `@derive(std.Json)` settings schema (`~/.config/lancet/settings.json`) and `Esc` copy-and-close state machine.
- `src/request.blood` — Reads a command line into a request and refuses what it can't do.
- `src/main.blood`, `src/bench.blood`, `src/core_tests.blood` — command line, benchmarks, and Blood unit tests.
- `src/mac/` — The Mac app itself, also in Blood. It calls Apple's frameworks (AppKit, ScreenCaptureKit, Vision, Carbon hotkeys) directly, without Objective-C, Swift or C in the repo: `objc.blood` sends the messages and builds the classes, `canvas.blood` & `editor.blood` are the editor, `palette.blood` is ⌘K, `prefs.blood` the settings, `overlay.blood` & `capture.blood` the picker and the capture, `scroll.blood` the stitching, `cli.blood` the commands.

## Install & Update

Requires macOS 15+ (Apple Silicon). No Blood compiler needed for prebuilt releases.

**Homebrew (easiest install & updates):**

```sh
brew install --cask neddes/lancet/lancet
# later:
brew upgrade --cask lancet
```

**One-line installer (macOS arm64):**

```sh
curl -fsSL https://lancet.dev/install.sh | bash
# later:
lancet update
```

**Direct DMG download:** [Lancet-macos-arm64.dmg](https://lancet.dev/download) (or [GitHub Releases](https://github.com/neddes/lancet/releases/latest)).

## Build from Source

Requires macOS 15+ (Apple Silicon) and the [Blood](https://blood-lang.org/) compiler (`v0.0.29`).

```sh
git clone https://github.com/neddes/lancet.git
cd lancet
./scripts/build.sh            # run tests, check, lint, and build build/Lancet.app
./scripts/build.sh --run      # build and launch Lancet.app in the menu bar
./scripts/build.sh --install  # build and install into /Applications/Lancet.app
./scripts/release.sh          # build signed .zip, .dmg, SHA256SUMS.txt & update Casks/lancet.rb
```

## License

[MIT](LICENSE)
