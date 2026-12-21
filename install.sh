#!/bin/zsh
# Builds Grabbit from source and installs it in ~/Applications.
# Usage: ./install.sh [folder]   Without a folder, Grabbit asks in its settings on first launch.
set -eu
cd "${0:A:h}"
folder="${1:-}"
folder="${folder/#\~/$HOME}"

# What the build needs. Everything else is checked by Grabbit itself (Settings, "Download tools").
command -v swiftc >/dev/null || { echo "Missing swiftc. Run: xcode-select --install"; exit 1; }

app="$HOME/Applications/Grabbit.app"
label=no.wiltrus.grabbit
support="$HOME/Library/Application Support/Grabbit"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$support"
if [ -n "$folder" ]; then
    mkdir -p "$folder"
    /usr/bin/python3 -I - "$folder" "$support/config.json" <<'PY'
import json, sys
from pathlib import Path
path = Path(sys.argv[2])
try:
    config = json.loads(path.read_text())
except (OSError, ValueError):
    config = {}
config["folder"] = sys.argv[1]
path.write_text(json.dumps(config, ensure_ascii=False, indent=2))
PY
fi

# Stop the running copy before replacing it.
pkill -x Grabbit 2>/dev/null || true
swiftc -O -target "$(uname -m)-apple-macos13" Sources/*.swift -o "$app/Contents/MacOS/Grabbit"
rm -rf "$app/Contents/Resources/sites"
cp save.py capture.js "$app/Contents/Resources/"
cp -R sites "$app/Contents/Resources/sites"
/usr/bin/python3 - "$app" "$label" <<'PY'
import sys, plistlib
from pathlib import Path
app, label = sys.argv[1:]
info = dict(CFBundleIdentifier=label, CFBundleName="Grabbit", CFBundleDisplayName="Grabbit",
            CFBundleExecutable="Grabbit", CFBundlePackageType="APPL", CFBundleVersion="1",
            CFBundleShortVersionString="0.2.0", LSMinimumSystemVersion="13.0", LSUIElement=True,
            NSDocumentsFolderUsageDescription="Saves your captures to the folder you chose.",
            NSDesktopFolderUsageDescription="Saves your captures to the folder you chose.",
            NSDownloadsFolderUsageDescription="Saves your captures to the folder you chose.")
Path(app, "Contents/Info.plist").write_bytes(plistlib.dumps(info))
PY
codesign --force --sign - "$app"

# Older installs started Grabbit with a LaunchAgent. Grabbit now has "Start at login" in its settings.
domain="gui/$(id -u)"
for old in "$label" no.local.stilfangst; do
    plist="$HOME/Library/LaunchAgents/$old.plist"
    if [ -f "$plist" ]; then
        launchctl bootout "$domain/$old" 2>/dev/null || true
        rm -f "$plist"
    fi
done
rm -rf "$HOME/Applications/Stilfangst.app"

open "$app"
echo "Done. Grabbit is in the menu bar. Open Settings there to set the shortcut and folder."
