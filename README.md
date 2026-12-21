# Grabbit

Point at something in your browser, press **⌃⌥S**, and it downloads. A small menu-bar app for macOS.

Supported today: Instagram, X/Twitter, Reddit, YouTube, Vimeo, Pinterest and Behance. More to come.

If you point at a post in a feed or list, that post is saved. Otherwise the page you are on is saved. The hotkey works in Aside, the browser. "Save copied link" in the menu works without it.

## Requirements
- A Mac (Apple silicon) with Aside and its command-line tool at `~/.local/bin/aside`
- Homebrew, then `brew install gallery-dl yt-dlp ffmpeg`
- Xcode command-line tools: `xcode-select --install`

## Install
```
git clone https://github.com/wiltrus/grabbit.git
cd grabbit
./install.sh
```
On first launch Grabbit asks where to save. Change it later from the menu ("Change save folder …"). You can also pass a folder to the installer, e.g. `./install.sh ~/Documents/Ref`. Run `install.sh` again to update. Your folder is kept. macOS may ask for folder access. Say yes.

## Use
- **⌃⌥S** in Aside: downloads what you are pointing at.
- Menu-bar icon: "Save copied link", "Save copied image", "Open save folder" and "Change save folder …".
- The icon shows ↓ while downloading, ✓ when saved and ! on failure.

## Limits
- The hotkey only works in Aside.
- YouTube is downloaded as H.264 up to 1080p. VP9 video is converted losslessly to H.264.
- DRM-protected and private videos cannot be downloaded.
- Only download what you have the right to use. Respect copyright.

## Uninstall
```
launchctl bootout gui/$(id -u)/no.wiltrus.grabbit
rm -rf ~/Applications/Grabbit.app ~/Library/LaunchAgents/no.wiltrus.grabbit.plist "$HOME/Library/Application Support/Grabbit"
```
