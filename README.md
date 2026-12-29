# Lancet

**A razor-sharp, native macOS screenshot, annotation, OCR, and agent CLI app written in [Blood](https://blood-lang.org/).**

**780 KB** native Apple Silicon binary · **0** Electron · **0** network calls · **Sub-millisecond** Blood pixel kernels · First-class **AI-agent CLI** (`--json`, headless capture, headless annotation, Apple Vision OCR).

![Lancet Editor](docs/screenshots/01-editor.jpg)

---

## Why Lancet

- **Instant `Esc` → Clipboard**: Capture, optionally annotate, press `Esc` — renders your annotated screenshot straight to the macOS pasteboard (PNG + TIFF), shows a tiny `Copied` menu-bar pill, and disappears.
- **Native Dark-Mode Craft**: Built on AppKit, CoreGraphics, ScreenCaptureKit, Apple Vision, and Carbon hotkeys. Lives quietly in the menu bar (`LSUIElement`) with a `⌘K` Quick Actions palette and crisp native Preferences (`⌘,`).
- **Built for Humans & AI Agents**: Every capture mode, Apple Vision OCR/QR, window listing, scrolling capture, and full headless annotation pipeline (`--highlight`, `--arrow`, `--text`, `--rect`, `--blur`, `--crop`, `--resize`, `--backdrop`) works from the `lancet` CLI with `--json` output.

| Quick Actions Palette (`⌘K`) | Preferences (`⌘,`) |
| --- | --- |
| ![Lancet Quick Actions Palette](docs/screenshots/02-palette.jpg) | ![Lancet Preferences](docs/screenshots/03-prefs-general.jpg) |

---

## Features

### Capture & Global Hotkeys
- **Fullscreen** (`⇧⌘1`) — captures the active display
- **Area / Section** (`⇧⌘2`) — frozen-screen overlay, hairline crosshair, live dimensions, `Space` to switch to Window picker
- **Active Window / App** (`⇧⌘3`) — with **Wallpaper**, **Transparent**, **Solid Color**, or **Trim shadow** framing
- **Scrolling / Full-Page** (`⇧⌘4`) — automated scroll capture stitched via Blood's native vertical-overlap matcher
- **Instant Text & QR Recognition** (`⌃⌥⌘O`) — local Apple Vision OCR + QR/barcode directly to clipboard
- **Repeat Area** & **Any Window** interactive picker

### Editor & Annotations
- **Drawing & Markup**: Select/Move (`V`), Arrow (`A` — straight/curved/double), Text (`T` — badge or plain), Smart Pixel Ruler (`D` — edge-snapping pixel distance), Rectangle (`R`), Oval (`O`), Line (`L`), Freehand Pen (`P`), Highlighter (`H`), Spotlight (`S`), Counter (`C`), Magnifier (`M`), Blur/Pixelate/Erase (`B`), Backdrop/Frame (`F`), Crop (`K`), Pin Floating Window (`⌘P`), Paste/Add Capture
- **Precision Inspection**: Live Color Picker + `#HEX` (`Tab` to copy), clickable `Image size` resize popover, smooth zoom (`⌘+` / `⌘-` / `⌘0` / pinch)
- **`⌘K` Quick Actions Palette**: Keyboard-first access to every tool and action

---

## CLI (for Scripts & Coding Agents)

`./scripts/build.sh` links the `lancet` CLI to `~/bin/lancet`:

```sh
# Launch menu-bar app
lancet

# Discover windows (machine-readable JSON)
lancet windows --json

# Capture modes (all support -o/--out, --copy, --open, --bg, --json)
lancet fullscreen -o screen.png
lancet area --rect 100,100,800,600 -o region.png
lancet window --app "Safari" --bg wallpaper -o window.png
lancet scrolling --app "Safari" -o fullpage.png

# Headless annotation & editing (repeatable ops in order)
lancet annotate input.png \
  --highlight 120,240,420,28 \
  --arrow 580,254,480,254 \
  --text 590,242,"Check latency" \
  --blur 80,600,260,36 \
  -o annotated.png

# Local Apple Vision OCR + QR recognition
lancet ocr image.png --json
lancet ocr --rect 0,0,800,600 --copy

# Benchmarks & config
lancet bench --json
lancet config get
```

---

## Benchmarks

Measured on Apple Silicon (`arm64`, `blood build --opt 3`) via `lancet bench`:

| Kernel (`src/imaging.blood`, `src/settings.blood`) | Workload | Avg | Min |
| --- | --- | ---: | ---: |
| `measure_edges` (Smart Pixel Ruler) | 3024×1964 Retina RGBA (2,000 px scan) | **7.6 µs** | 7.1 µs |
| `find_scroll_overlap` (Scroll Stitcher) | 1200×1000 Retina frames | **145.0 µs** | 140.9 µs |
| `should_use_jpeg` (Auto PNG/JPEG) | 3024×1964 Retina RGBA (25,600 samples) | **155.6 µs** | 110.5 µs |
| `pixelate_region` (Blur/Mosaic) | 600×200 ROI in 3024×1964 | **591.0 µs** | 368.7 µs |
| Settings JSON roundtrip | Full schema + 8 hotkeys | **1.8 µs** | 1.7 µs |

Binary size: **780 KB** (`Lancet.app/Contents/MacOS/lancet`).

---

## Build from Source

Requires macOS 15+ (Apple Silicon) and the [Blood](https://blood-lang.org/) compiler (`v0.0.26`).

```sh
git clone https://github.com/neddes/lancet.git
cd lancet
./scripts/build.sh            # run tests, check, lint, and build build/Lancet.app
./scripts/build.sh --run      # build and launch Lancet.app in the menu bar
./scripts/build.sh --install  # build and install into /Applications/Lancet.app
```

---

## Architecture

- `package.blood` — Blood package manifest with `Ffi.macos` compiling and linking the native macOS host directly in `blood build`.
- `src/main.blood` — Entry point and CLI parser (`--json`, capture, OCR, headless annotate, bench).
- `src/imaging.blood` — Pure Blood pixel kernels: smart edge-snapping ruler, auto PNG/JPEG entropy classifier, scroll-stitch overlap matcher, pixelate kernel, and `#RRGGBB` formatting.
- `src/settings.blood` — `@derive(std.Json)` settings schema and `~/.config/lancet/settings.json` persistence.
- `src/document.blood` — `Esc` copy-and-close state machine and fit-zoom math.
- `src/bench.blood` & `src/core_tests.blood` — Native Blood benchmarks and unit tests (`blood test`).
- `macos/bs_*.m` & `macos/lancet_bridge.h` — Native AppKit, ScreenCaptureKit, Apple Vision, and Carbon hotkeys shell.

## License

[MIT](LICENSE)
