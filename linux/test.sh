#!/usr/bin/env bash
# Run after build.sh on Linux with the runtime tools configured.
set -euo pipefail
bin="$(cd "$(dirname "$0")/.." && pwd)/build/lancet-linux"
tmp=$(mktemp -d)
trap 'rm -r -- "$tmp"' EXIT
cd "$tmp"
reject() {
    if "$bin" "$@" --json > error.json; then echo "Unexpected success: $*" >&2; exit 1; fi
    grep -Eq '"ok": *false' error.json
}
printf '<body style="height:1700px;font:40px sans-serif">Testing Lancet and Recor</body>' >fixture.html
url="file://$tmp/fixture.html"
"$bin" web "$url" -o page.png --json
"$bin" fullpage "$url" -o full.png
"$bin" area "$url" --rect 0,0,550,80 -o title.png
for f in page full title; do file "$f.png"; done > dimensions
grep -q 'page.png:.*1440 x 900' dimensions
grep -q 'full.png:.*1440 x 1716' dimensions
grep -q 'title.png:.*550 x 80' dimensions
"$bin" ocr title.png --json | grep -q 'Testing Lancet and Recor'
"$bin" annotate page.png --arrow 580,130,350,55 --text 530,155,100% --backdrop gradient -o note.png
"$bin" annotate title.png --pixelate 20,20,90,35 --blur 130,20,45,46 --crop 0,0,400,80 --resize 200,40 -o mask.png
file mask.png | grep -q '200 x 40'
reject area "$url" --rect 4000,4000,30,30 -o bad.png
reject web http://127.0.0.1:1 -o bad.png
reject annotate title.png --crop 999,999,20,20 -o bad.png
reject annotate title.png --crop 540,0,20,10 -o bad.png
reject annotate title.png --rect 999,999,20,20 -o bad.png
test ! -e bad.png
echo 'Lancet checks passed'
