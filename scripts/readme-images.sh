#!/bin/zsh
# Makes the README's pictures in docs/images from scripts/render-previews.sh's, which show made-up
# grabs. Run that first. Needs ffmpeg.
set -euo pipefail
cd "${0:A:h}/.."
IN=build/previews
OUT=docs/images
mkdir -p "$OUT"
# picture <from> <to> <filters>: a 256-colour PNG, which is a fraction of the size.
picture() {
    ffmpeg -nostdin -v error -y -i "$IN/$1" -frames:v 1 -update 1 -vf \
        "$3,split[a][b];[a]palettegen=max_colors=256:reserve_transparent=1[p];[b][p]paletteuse=dither=sierra2_4a" \
        "$OUT/$2"
}
for look in light dark; do
    picture welcome-1-hello-$look.png welcome-$look.png "scale=600:-1:flags=lanczos"
    # The first two rows.
    picture history-$look.png history-$look.png "crop=iw:ih*0.735:0:0,scale=1200:-1:flags=lanczos"
done
# The eight states at large size: the first row is a light menu bar, the second a dark one.
picture menubar-states.png menubar-light.png "crop=2192:224:0:0,scale=1096:-1:flags=lanczos"
picture menubar-states.png menubar-dark.png "crop=2192:224:0:232,scale=1096:-1:flags=lanczos"
ls -l "$OUT"
