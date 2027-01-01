#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest=$PWD/build
mkdir -p "$dest"
work=$(mktemp -d)
trap 'rm -r -- "$work"' EXIT
mkdir "$work/src"
cp src/{request,imaging,png,wallpaper}.blood linux/*.blood "$work/src/"
cd "$work"
echo 'Workspace { toolchain: "0.0.29", members: ["."] }' >workspace.blood
echo 'Package { name: "lancet", version: "0.1.0", entry: "lancet.main", ffi: Ffi { symbols: ["bs_core_*"] } }' >package.blood
blood build lancet.main --opt 3 -o "$dest/lancet-linux"
