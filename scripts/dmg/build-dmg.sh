#!/bin/bash
# Builds the styled disk image: a picture behind the icons, and the icons in place.
#   scripts/dmg/build-dmg.sh <Grabbit.app> <out.dmg> <volume name> <build folder>
# It needs dmgbuild, which it installs into <build folder>/dmg-venv the first time (needs the internet once).
set -euo pipefail
app=${1:?Usage: build-dmg.sh <Grabbit.app> <out.dmg> <volume name> <build folder>}
dmg=${2:?}; volname=${3:?}; build=${4:?}
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$build/obj"
work=$build/obj/dmg-art
rm -rf "$work"; mkdir -p "$work"

# The scene: draw it big, then make the normal and the Retina picture, and join them into one file.
[[ -x $build/obj/render-background ]] || swiftc -O "$here/render-background.swift" -o "$build/obj/render-background"
"$build/obj/render-background" "$here/background.html" "$work/big.png"
sips -s format tiff -z 460 660 -s dpiWidth 72 -s dpiHeight 72 "$work/big.png" --out "$work/1x.tiff" >/dev/null
sips -s format tiff -z 920 1320 -s dpiWidth 144 -s dpiHeight 144 "$work/big.png" --out "$work/2x.tiff" >/dev/null
tiffutil -cathidpicheck "$work/1x.tiff" "$work/2x.tiff" -out "$work/background.tiff" >/dev/null 2>&1

venv=$build/dmg-venv
if [[ ! -x $venv/bin/dmgbuild ]]; then
    python3 -m venv "$venv"
    "$venv/bin/pip" install --quiet --disable-pip-version-check "dmgbuild==1.6.5"
fi

cp "$here/../dmg-readme.txt" "$work/How to open Grabbit.txt"
rm -f "$dmg"
"$venv/bin/dmgbuild" -s "$here/settings.py" \
    -D app="$app" -D note="$work/How to open Grabbit.txt" -D picture="$work/background.tiff" \
    "$volname" "$dmg" >/dev/null
rm -rf "$work"
