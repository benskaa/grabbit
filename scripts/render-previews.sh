#!/bin/zsh
# Draws the History window and the Save To and Recent menus offscreen with made-up grabs, into
# build/previews/. Doesn't start Grabbit or show anything on screen.
set -euo pipefail
setopt extended_glob
cd "${0:A:h}/.."
OUT=build/previews
SAMPLES=build/obj/preview-samples
mkdir -p "$OUT" "$SAMPLES" build/obj
# Everything but the app's own main.swift, which would start Grabbit.
swiftc -O -target "$(uname -m)-apple-macos13" Sources/^main.swift(.) scripts/preview/history/main.swift \
    -o build/obj/preview
VIDEO=()
if command -v ffmpeg >/dev/null; then
    ffmpeg -nostdin -v error -y -f lavfi -i "testsrc2=size=1280x720:rate=25" -t 42 -pix_fmt yuv420p \
        -c:v libx264 -preset ultrafast "$SAMPLES/clip.mp4" && VIDEO=("$PWD/$SAMPLES/clip.mp4")
fi
build/obj/preview "$PWD/$OUT" "$PWD/$SAMPLES/files" $VIDEO
