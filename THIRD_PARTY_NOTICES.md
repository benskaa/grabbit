# Third-party software

Grabbit's own code (the app, the browser extension, `save.py`, `capture.js` and the site files) is under the MIT License in `LICENSE`.

The Grabbit app from the DMG also carries the programs below. They run as separate programs that Grabbit starts. Each keeps its own license, and none of them is changed. The exact versions and download addresses are in `scripts/tools.json`.

| Program | What Grabbit uses it for | License | Source |
|---|---|---|---|
| Python 3.12 (python-build-standalone) | Runs Grabbit's download engine | PSF License 2.0 and the licenses of the libraries it includes | https://github.com/astral-sh/python-build-standalone, https://www.python.org |
| yt-dlp | Downloads video | The Unlicense (public domain) | https://github.com/yt-dlp/yt-dlp |
| yt-dlp-ejs | Handles YouTube player scripts | Unlicense, MIT and ISC | https://github.com/yt-dlp/ejs |
| QuickJS-ng | Runs the YouTube scripts | MIT (see `Contents/Resources/QuickJS-LICENSE.txt`) | https://github.com/quickjs-ng/quickjs |
| gallery-dl | Downloads images and galleries | GNU GPL v2 | https://github.com/mikf/gallery-dl |
| requests, urllib3, idna, certifi, charset-normalizer | Used by gallery-dl | Apache 2.0, MIT, BSD-3-Clause, MPL 2.0, MIT | https://pypi.org |
| FFmpeg (static builds by Martin Riedl) | Joins video and audio, converts VP9 to H.264 | GNU GPL v3 or later | https://ffmpeg.martin-riedl.de, https://ffmpeg.org/download.html#get-sources |

## GPL programs

gallery-dl and FFmpeg are under the GNU General Public License. You may get their complete source code, for the exact versions in this app, from the addresses above. If an address stops working, open an issue in the Grabbit repository and the source will be provided for at least three years after the release that carried it.

The full license texts are at https://www.gnu.org/licenses/gpl-2.0.txt, https://www.gnu.org/licenses/gpl-3.0.txt, https://docs.python.org/3/license.html and in the folders of each package inside the app (`Contents/Resources/vendor`, `Contents/Resources/python`).
