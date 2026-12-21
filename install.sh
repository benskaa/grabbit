#!/bin/zsh
# Usage: ./install.sh [folder]   Without a folder, Grabbit asks on first launch.
set -eu
cd "${0:A:h}"
folder="${1:-}"
# Keep the folder from an earlier install (or from Stilfangst, Grabbit's predecessor).
if [ -z "$folder" ]; then
    for cfg in "$HOME/Library/Application Support/Grabbit/config.json" "$HOME/Library/Application Support/Stilfangst/config.json"; do
        [ -f "$cfg" ] || continue
        folder=$(/usr/bin/python3 -I -c 'import json,sys; c=json.load(open(sys.argv[1])); print(c.get("folder") or c.get("mappe") or "")' "$cfg" 2>/dev/null || true)
        [ -n "$folder" ] && break
    done
fi
folder="${folder/#\~/$HOME}"

# Check requirements before installing anything.
missing=()
command -v swiftc >/dev/null || missing+=("swiftc (run: xcode-select --install)")
gdl="$HOME/.local/bin/gallery-dl"; [ -x "$gdl" ] || gdl=/opt/homebrew/bin/gallery-dl
[ -x "$gdl" ] || missing+=("gallery-dl (run: brew install gallery-dl)")
[ -x /opt/homebrew/bin/yt-dlp ] || missing+=("yt-dlp (run: brew install yt-dlp)")
[ -x /opt/homebrew/bin/ffmpeg ] || missing+=("ffmpeg (run: brew install ffmpeg)")
[ -x "$HOME/.local/bin/aside" ] || missing+=("Aside with its command-line tool at ~/.local/bin/aside")
if (( ${#missing} )); then
    echo "Missing:"; printf ' - %s\n' "${missing[@]}"; exit 1
fi

app="$HOME/Applications/Grabbit.app"
label=no.wiltrus.grabbit
plist="$HOME/Library/LaunchAgents/$label.plist"
config="$HOME/Library/Application Support/Grabbit"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$HOME/Library/LaunchAgents" "$config"
if [ -n "$folder" ]; then
    mkdir -p "$folder"
    /usr/bin/python3 -I -c 'import json,sys; json.dump({"folder": sys.argv[1]}, open(sys.argv[2], "w"), ensure_ascii=False)' "$folder" "$config/config.json"
fi
swiftc main.swift -o "$app/Contents/MacOS/Grabbit"
cp save.py capture.js "$app/Contents/Resources/"
/usr/bin/python3 - "$app" "$label" "$plist" <<'PY'
import sys,plistlib
from pathlib import Path
app,label,plist=sys.argv[1:]
info=dict(CFBundleIdentifier=label,CFBundleName="Grabbit",CFBundleExecutable="Grabbit",
          CFBundlePackageType="APPL",CFBundleVersion="1",LSUIElement=True,
          NSDocumentsFolderUsageDescription="Saves your captures to the folder you chose.",
          NSDesktopFolderUsageDescription="Saves your captures to the folder you chose.",
          NSDownloadsFolderUsageDescription="Saves your captures to the folder you chose.")
Path(app,"Contents/Info.plist").write_bytes(plistlib.dumps(info))
agent=dict(Label=label,ProgramArguments=[app+"/Contents/MacOS/Grabbit"],RunAtLoad=True,
           StandardOutPath=str(Path.home()/"Library/Logs/Grabbit.log"))
Path(plist).write_bytes(plistlib.dumps(agent))
PY
codesign --force --sign - "$app"
domain="gui/$(id -u)"
if launchctl print "$domain/$label" >/dev/null 2>&1; then
    launchctl bootout "$domain/$label"
    for attempt in {1..50}; do
        launchctl print "$domain/$label" >/dev/null 2>&1 || break
        sleep 0.1
    done
fi
launchctl bootstrap "$domain" "$plist"

# Remove Stilfangst if it was installed before.
if [ -f "$HOME/Library/LaunchAgents/no.local.stilfangst.plist" ]; then
    launchctl bootout "$domain/no.local.stilfangst" 2>/dev/null || true
    rm -f "$HOME/Library/LaunchAgents/no.local.stilfangst.plist"
    rm -rf "$HOME/Applications/Stilfangst.app"
fi
if [ -n "$folder" ]; then echo "Done. Saving to $folder. Press ⌃⌥S in Aside."
else echo "Done. Grabbit will ask where to save when it starts. Then press ⌃⌥S in Aside."; fi
