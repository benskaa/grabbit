# Grabbit

Point at something in your browser, press a shortcut (**⌃⌥S** by default), and it downloads. A small menu-bar app for macOS.

Supported today: Instagram, X/Twitter, Reddit, YouTube, Vimeo, Pinterest and Behance. [Adding a site](docs/adding-a-site.md) takes one small JSON file.

If you point at a post in a feed or list, that post is saved. Otherwise the page you are on is saved. The shortcut works in Aside, the browser. "Save copied link" in the menu works without it.

## Requirements
- A Mac with macOS 13 or later
- Aside with its command-line tool at `~/.local/bin/aside` (only for the shortcut)
- Homebrew, then `brew install gallery-dl yt-dlp ffmpeg`
- Xcode command-line tools: `xcode-select --install`

## Install
```
git clone https://github.com/wiltrus/grabbit.git
cd grabbit
./install.sh
```
Grabbit opens its settings on first launch. Run `install.sh` again to update. Your settings are kept. macOS may ask for folder and notification access. Say yes.

## Settings
Menu-bar icon → **Settings …**
- **Shortcut:** click it and press the keys you want. Grabbit tells you if another app already uses them.
- **Save to:** the folder for everything Grabbit saves.
- **Video quality:** *Compatible* is H.264 up to 1080p, which opens in Premiere and QuickTime. *Best available* can be VP9 or AV1 in 4K.
- **Notifications:** one when a download finishes or fails. Click a finished one to show the file in Finder. A failed one says why, and offers to open the post.
- **Start at login.**
- **Download tools:** shows whether yt-dlp, gallery-dl and ffmpeg are found, and how to install what's missing. Sites change often, so Grabbit also updates the tools in the background once a week if it manages them itself.

## Use
- **Shortcut** in Aside: downloads what you are pointing at.
- Menu-bar icon: "Save copied link", "Save copied image", "Show last saved in Finder", "Open save folder", "Settings …" and "Update download tools".
- The icon shows ↓ while downloading, ✓ when saved and ! on failure.

## Limits
- The shortcut only works in Aside.
- VP9 video is converted losslessly to H.264, so it opens in Premiere.
- DRM-protected and private videos cannot be downloaded. A post that needs a login can't be fetched yet.
- Only download what you have the right to use. Respect copyright.

## Development
```
python3 -m unittest discover -s tests     # link recognition, site files, error messages
cd tests && npm install && npm test        # the pointer logic, on small fake pages
```
Layout: `Sources/` is the Swift menu-bar app, `save.py` the download engine, `capture.js` reads the pointer in the browser, and `sites/` has one file per site.

## Uninstall
```
pkill -x Grabbit
rm -rf ~/Applications/Grabbit.app "$HOME/Library/Application Support/Grabbit"
```
Turn off "Start at login" in Settings first.
