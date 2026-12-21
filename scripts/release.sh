#!/bin/zsh
# Builds the two DMGs for a release: one for Apple silicon, one for Intel Macs.
# Signs and notarizes them when GRABBIT_SIGN_IDENTITY is set (see scripts/notarize.sh).
# Doesn't publish anything. Upload the DMGs to a GitHub Release yourself when you're ready.
set -euo pipefail
cd "${0:A:h}/.."
version=$(<VERSION)
for arch in arm64 x86_64; do
    scripts/build-app.sh --arch $arch --dmg
done
if [[ -n ${GRABBIT_SIGN_IDENTITY:-} ]]; then
    for dmg in build/Grabbit-$version-*.dmg; do scripts/notarize.sh "$dmg"; done
fi
cd build && shasum -a 256 Grabbit-$version-*.dmg | tee Grabbit-$version.sha256
