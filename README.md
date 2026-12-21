<p align="center"><img src="assets/icon-1024.png" width="160" alt="Grabbit: a rabbit in a bandit mask running off with a file"></p>

# Grabbit

Point at something in your browser, press **⌃⌥S**, and it's saved. A small menu-bar app for macOS that keeps references from the web in one folder.

Works on any website: point at a picture or a video and that file is saved. Instagram, X/Twitter, Reddit, YouTube, Vimeo, Pinterest, Behance, TikTok, Facebook, LinkedIn, Threads, Dribbble and ArtStation get special handling, so the whole post is saved: every picture of a carousel, at the largest size the site offers. [Adding a site](docs/adding-a-site.md) takes one small JSON file.

Point at a post in a feed and that post is saved. Otherwise the page you are on is saved. On other sites, Grabbit saves the largest version of the picture under the pointer, or the video. Images keep full resolution. Video is saved as H.264 MP4, so it opens in Premiere and QuickTime.

What was grabbed gets a thin outline in the page for half a second. While a video downloads, a small badge on the rabbit in the menu bar fills up, and the menu says how far it is. When it’s saved, the rabbit ducks and pops up with a check mark. **Cancel Download** in the menu stops it.

## History and folders
- **History** (**Recent** → **Show All in History** in the menu) shows everything Grabbit saved, newest first, with the site, the account and the date. Search by site, account or file name. Drag a thumbnail into Finder, Premiere or Photoshop to use the file. Right-click to show it in Finder, open the post it came from, copy a credit line (*Photo: @natgeo / Instagram*) or remove it from the history. The history keeps the last 500 grabs and forgets files you have deleted.
- In **History**, the arrows move, Return opens, Space shows Quick Look, Delete removes from the history (never the file, and ⌘Z undoes it), ⌘F searches and Escape shows everything again.
- **Recent** in the menu shows the last five. Click one to show it in Finder.
- **Save To** in the menu switches between the folders you have saved to lately, one per project. The next grab goes to the folder with the check mark.

## Install

1. [Download Grabbit](https://github.com/wiltrus/grabbit/releases/latest) for **Apple silicon** or **Intel**. Check Apple menu → About This Mac. Choose Apple silicon if you see an Apple M-series chip.
2. Open the DMG, drag Grabbit onto **Applications**, then open Grabbit from Applications in Finder.
3. If macOS says it can’t verify Grabbit, click **Done**. If you trust the download, go to System Settings → Privacy & Security, click **Open Anyway** next to Grabbit and confirm.
4. Choose a folder. You can skip browser setup. Everything you need to save a copied link or picture comes with the app.

**Try it now.** Copy a picture or a public video link. Click the rabbit in the menu bar at the top of the screen and choose **Save from Clipboard**. If asked, allow access to your chosen folder. Click the rabbit again and choose **Recent** to find your file.

## Updating

Grabbit checks GitHub daily. Click the notification to update and restart, or choose **Check for Updates** in Settings or the menu bar. Grabbit verifies the disk image against the checksum in the same release. **Update** next to **Download tools** in Settings updates the downloaders separately.

## Browsers

| Browser | What Grabbit saves | Setup |
|---|---|---|
| Chrome, Arc, Brave, Edge, Vivaldi | The post under the pointer | Add the extension once: menu-bar icon → **Settings…** → **Set Up…** |
| Firefox | The post under the pointer | Menu-bar icon → **Settings…** → **Set Up…** → **Firefox**. Repeat after each Firefox restart. Without the extension, copy the link and use **Save from Clipboard**. |
| Safari | The page in front | None. macOS asks once if Grabbit may read Safari's address |
| Aside | The post under the pointer | If the shortcut doesn’t work, copy the link and use **Save from Clipboard** |
| Any other app | A copied link or image | Menu-bar icon → **Save from Clipboard** |

The extension only talks to the Grabbit app on your Mac. It reads the page when you press the shortcut, never otherwise, and sends nothing anywhere else.

## Settings
Menu-bar icon → **Settings…**
- **Shortcut:** click it and press the keys you want. Grabbit tells you if another app already uses them.
- **Save to:** the folder for everything Grabbit saves. Asked on first launch.
- **File names:** *Date and site* (`2026-12-21_Instagram_C0ffee_01.jpg`), or with the account when the site tells it (`2026-12-21_@natgeo_Instagram_C0ffee_01.jpg`, or the account first). Grabbit knows a post it already has under any of them.
- **Video quality:** *Compatible* is H.264 up to 1080p. *Best available* can be VP9 or AV1 in 4K.
- **Browser:** shows where the extension is connected.
- **Use login:** for posts that need you to be logged in, like private Instagram accounts. Pick the browser you're logged in with, and Grabbit borrows its cookies while downloading. Off by default. macOS may ask once for access to that browser's Keychain item. Leave it off for public posts.
- **Notify me when a grab finishes or fails.** A failed one says why.
- **Start Grabbit when I log in.**
- **Download tools:** shows whether Grabbit is ready to save. Grabbit checks for download fixes once a week. **Update** does it now.

## Limits
- DRM-protected video can't be downloaded.
- Some sites stream video in pieces that Grabbit can’t save. Pictures drawn on a canvas can't be saved.
- In Safari or a supported Chromium browser without the extension, open the post itself before pressing the shortcut.
- Dribbble shuts out downloaders. Point at the picture or video itself. For a copied Dribbble link, choose your browser under **Use login** and have Dribbble open in it.
- LinkedIn pictures come at the size LinkedIn shows visitors who aren't logged in (up to 1280 px).

## Responsible use
Grabbit is for collecting references you're allowed to keep. Respect copyright and each site's terms. Don't republish other people's work without permission. You are responsible for what you download.

## Development

**From source:**
```
git clone https://github.com/wiltrus/grabbit.git
cd grabbit
./install.sh
```
This builds Grabbit with Python, yt-dlp, gallery-dl and ffmpeg inside and puts it in `~/Applications`. It needs Xcode's command-line tools (`xcode-select --install`). Run it again to update. Your settings are kept.

```
python3 -I -m unittest discover -s tests   # link rules, site files, error messages, extension build
python3 -I scripts/live-check.py --no-login  # real downloads into a temporary folder (needs Python 3.11+)
cd tests && npm install && npm test         # the pointer logic, on small fake pages
scripts/build-app.sh --no-tools             # quick build into build/Grabbit.app
scripts/build-app.sh                        # build with all tools bundled
scripts/clean-mac-check.sh                  # real picture and video with an empty home and no external tools
scripts/check-engine.sh                     # the app's side of progress and Cancel, with a stand-in engine
scripts/render-previews.sh                  # every window and the menu-bar icon offscreen into build/previews, and a check of the keys
```

| Path | What it is |
|---|---|
| `Sources/` | The Swift menu-bar app |
| `Host/` | `grabbit-host`, the small helper browsers start to talk to the app |
| `extension/` | The browser extension. `scripts/build-extension.py` adds the rules from `capture.js` and `sites/` |
| `save.py` | The download engine |
| `capture.js` | Finds the post under the pointer. Shared by Aside and the extension |
| `sites/` | One file per site |
| `scripts/` | Build, release and notarization |

### Releases
`scripts/release.sh` builds one DMG per processor type into `build/`. With an Apple Developer ID it also signs and notarizes them (see `scripts/notarize.sh`). It never publishes anything. The exact versions of the bundled tools, with checksums, are in `scripts/tools.json`.

## Uninstall
Turn off "Start Grabbit when I log in" in Settings, quit Grabbit, then:
```
rm -rf ~/Applications/Grabbit.app /Applications/Grabbit.app "$HOME/Library/Application Support/Grabbit"
rm -f "$HOME/Library/Application Support/"*/NativeMessagingHosts/no.wiltrus.grabbit.json \
      "$HOME/Library/Application Support/"*/*/NativeMessagingHosts/no.wiltrus.grabbit.json
```
Remove the extension from your browser's extensions page.

## License
MIT, see `LICENSE`. The DMG also carries Python, yt-dlp, gallery-dl, QuickJS-ng and FFmpeg under their own licenses, see `THIRD_PARTY_NOTICES.md`.
