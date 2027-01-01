# Lancet on headless Linux

Run `./linux/build.sh` from the repository with Blood 0.0.29 and Clang 16+ on Linux. It builds `build/lancet-linux` in isolation from the Mac target. The Linux entry point shares the Blood request parser, pixel ruler, mosaic filter, PNG encoder and frame compositor.

The Blood CLI starts a local ChromeDriver on a system-assigned port for each web capture. Supply matching Chromium and ChromeDriver binaries with `LANCET_CHROME` and `LANCET_DRIVER`. It uses a fresh browser session with no saved logins. Use an existing headless browser test to reach authenticated states, then pass the PNG to annotate. No Mac access is needed.

Install ImageMagick 7, DejaVu Sans, Tesseract with English and Dutch, zbar-tools, curl and GNU coreutils. Set `LANCET_MAGICK`, `LANCET_FONT` and `LANCET_OCR` to the corresponding absolute paths for nonstandard installations. The default paths are /usr/bin/magick, /usr/share/fonts/truetype/dejavu/DejaVuSans.ttf and /usr/bin/tesseract.

## Smoke test

Run in a new directory with the binary on PATH as lancet.

```sh
printf '<body style="height:1700px;font:40px sans-serif">Testing Lancet and Recor</body>' >fixture.html
lancet web "file://$PWD/fixture.html" --width 1440 --height 900 -o page.png --json
lancet fullpage "file://$PWD/fixture.html" -o full.png
lancet area "file://$PWD/fixture.html" --rect 0,0,550,80 -o title.png
lancet ocr title.png --json
lancet annotate page.png --arrow 580,130,350,55 --text 530,155,Title --backdrop gradient -o note.png
lancet annotate title.png --pixelate 20,20,90,35 --blur 130,20,45,46 -o mask.png
! lancet annotate title.png --rect 999,999,20,20 --json
```

Expect 1440×900, 1440×1716 and 550×80 PNGs, readable text and an error for the last operation. Coordinates are 1× pixels. Wait time is in milliseconds. Use `--wait` for delayed content. A full-page capture uses the document size after waiting. It does not scroll to load lazy content. The maximum is 50 million pixels and 30,000 pixels high.

Window and fullscreen modes refer to the browser viewport. A physical desktop, app selector, clipboard, wallpaper, interactive editor and native Mac OCR are unavailable. ImageMagick renders drawing operations, so text, blur and shapes can differ. Erase uses a uniform sampled fill. Use solid filled rectangles to cover sensitive data and inspect the output before sharing.

Run `./linux/test.sh` after building to exercise browser capture, OCR, annotations and invalid input handling in a temporary directory. Capture and crop rectangles must fit inside the page or image.
