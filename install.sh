#!/bin/zsh
# Bruk: ./install.sh [mappe]   Standard mappe: ~/Documents/Grabbit
set -eu
cd "${0:A:h}"
gammel="$HOME/Library/Application Support/Stilfangst/config.json"
mappe="${1:-}"
# Tar over mappen fra Stilfangst, forgjengeren til Grabbit, hvis den finnes.
if [ -z "$mappe" ] && [ -f "$gammel" ]; then
    mappe=$(/usr/bin/python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["mappe"])' "$gammel" 2>/dev/null || true)
fi
mappe="${mappe:-$HOME/Documents/Grabbit}"
mappe="${mappe/#\~/$HOME}"

# Sjekk det som trengs før noe installeres.
mangler=()
command -v swiftc >/dev/null || mangler+=("swiftc (kjør: xcode-select --install)")
gdl="$HOME/.local/bin/gallery-dl"; [ -x "$gdl" ] || gdl=/opt/homebrew/bin/gallery-dl
[ -x "$gdl" ] || mangler+=("gallery-dl (kjør: brew install gallery-dl)")
[ -x /opt/homebrew/bin/yt-dlp ] || mangler+=("yt-dlp (kjør: brew install yt-dlp)")
[ -x /opt/homebrew/bin/ffmpeg ] || mangler+=("ffmpeg (kjør: brew install ffmpeg)")
[ -x "$HOME/.local/bin/aside" ] || mangler+=("Aside med kommandolinjeverktøyet ~/.local/bin/aside")
if (( ${#mangler} )); then
    echo "Mangler:"; printf ' - %s\n' "${mangler[@]}"; exit 1
fi

app="$HOME/Applications/Grabbit.app"
label=no.wiltrus.grabbit
plist="$HOME/Library/LaunchAgents/$label.plist"
config="$HOME/Library/Application Support/Grabbit"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$HOME/Library/LaunchAgents" "$config" "$mappe"
/usr/bin/python3 -I -c 'import json,sys; json.dump({"mappe": sys.argv[1]}, open(sys.argv[2], "w"), ensure_ascii=False)' "$mappe" "$config/config.json"
swiftc main.swift -o "$app/Contents/MacOS/Grabbit"
cp save.py capture.js "$app/Contents/Resources/"
/usr/bin/python3 - "$app" "$label" "$plist" <<'PY'
import sys,plistlib
from pathlib import Path
app,label,plist=sys.argv[1:]
info=dict(CFBundleIdentifier=label,CFBundleName="Grabbit",CFBundleExecutable="Grabbit",
          CFBundlePackageType="APPL",CFBundleVersion="1",LSUIElement=True,
          NSDocumentsFolderUsageDescription="Lagrer referanser i mappen du valgte.",
          NSDesktopFolderUsageDescription="Lagrer referanser i mappen du valgte.",
          NSDownloadsFolderUsageDescription="Lagrer referanser i mappen du valgte.")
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

# Fjern Stilfangst hvis den er installert fra før.
if [ -f "$HOME/Library/LaunchAgents/no.local.stilfangst.plist" ]; then
    launchctl bootout "$domain/no.local.stilfangst" 2>/dev/null || true
    rm -f "$HOME/Library/LaunchAgents/no.local.stilfangst.plist"
    rm -rf "$HOME/Applications/Stilfangst.app"
fi
echo "Ferdig. Lagrer i $mappe. Trykk ⌃⌥S i Aside."
