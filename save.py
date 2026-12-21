"""Grabbit's download engine.

Run as `python3 -I save.py <mode>`, with input on stdin and one line of JSON on stdout.

Modes:
  url     stdin is text with one link: a post, a picture or video file, or a page. Downloads it.
  png     stdin is a PNG. Saves it.
  doctor  Checks the tools Grabbit needs.
  update  Updates the download tools.

Sites are described by the JSON files in sites/. See docs/adding-a-site.md.
"""
import atexit
import datetime
import fcntl
import hashlib
import html
import ipaddress
import json
import os
import plistlib
import re
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import unicodedata
from contextlib import contextmanager, nullcontext
from pathlib import Path
from urllib.parse import unquote, urljoin, urlsplit

HERE = Path(__file__).resolve().parent
SUPPORT = Path.home() / "Library/Application Support/Grabbit"
# Updated copies first, then the tools inside the app, then the user's own (Homebrew and friends).
# ffmpeg and ffprobe are called by name, here and by yt-dlp, so the order matters.
os.environ["PATH"] = ":".join([str(SUPPORT / "bin"), str(HERE / "bin"), str(Path.home() / ".local/bin"),
                               "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"])
MEDIA = {".jpg", ".jpeg", ".webp", ".png", ".gif", ".avif", ".mp4", ".webm", ".mov", ".mkv", ".m4v"}
IDLE_SECONDS = 15
HOST_PREFIX = re.compile(r"^(?:www|mobile|old|new|m)\.")


# ---------------------------------------------------------------- configuration

def load_config():
    config = {"folder": "~/Documents/Grabbit", "quality": "compatible"}
    try:
        config.update(json.loads((SUPPORT / "config.json").read_text()))
    except (OSError, ValueError):
        pass
    return config


def root_folder():
    return Path(os.path.expanduser(str(load_config().get("folder") or "~/Documents/Grabbit")))


ROOT = root_folder()


def day():
    return datetime.date.today().isoformat()


# ---------------------------------------------------------------- site plugins

def load_sites():
    """Bundled sites first, then the user's own in ~/Library/Application Support/Grabbit/sites.
    A user file with the same name replaces the bundled one."""
    files = {}
    for folder in (HERE / "sites", SUPPORT / "sites"):
        if folder.is_dir():
            for path in sorted(folder.glob("*.json")):
                files[path.name] = path
    sites = []
    for name, path in sorted(files.items()):
        try:
            sites.append(json.loads(path.read_text()))
        except (OSError, ValueError):
            print(f"Skipped broken site file {name}", file=sys.stderr)
    return sites


SITES = load_sites()


def expand(template, match):
    """$1..$9 are the regex groups of the match. $0 is the whole matched path."""
    return re.sub(r"\$(\d)", lambda x: (match.group(int(x[1])) if int(x[1]) else match.string) or "", template)


def safe_name(key):
    """The key becomes part of file names and a glob pattern. A loose rule in someone's own site
    file could put "/", ".." or "*" from the link into it, so only letters, digits, - and _ stay."""
    return re.sub(r"[^\w-]", "_", key)


def parse(url):
    """Returns a dict describing the post, or None if no site recognises the link."""
    u = urlsplit(url)
    if u.scheme != "https" or not u.hostname:
        return None
    host = HOST_PREFIX.sub("", u.hostname.lower())
    for site in SITES:
        for rule in site["rules"]:
            if not re.fullmatch(rule["host"], host):
                continue
            target = u.path + ("?" + u.query if rule.get("query") and u.query else "")
            m = re.fullmatch(rule["url"], target)
            if not m:
                continue
            canonical = expand(rule["canonical"], m)
            return {
                "site": site,
                "key": safe_name(rule.get("key", site["key"]) + "_" + expand(rule["id"], m)),
                "source": canonical,
                "video_url": expand(rule["videoUrl"], m) if "videoUrl" in rule else canonical,
                "methods": [rule["method"]] if "method" in rule
                           else site.get("download", {}).get("methods", ["gallery", "video"]),
            }
    return None


# ---------------------------------------------------------------- any other site

GENERIC_IMAGE = {".jpg", ".jpeg", ".png", ".webp", ".gif", ".avif"}
GENERIC_VIDEO = {".mp4", ".mov", ".webm", ".m4v"}
FROM_PAGE = "#grabbit-from="
# Some servers refuse downloads that don't look like they come from a browser.
USER_AGENT = ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
              "(KHTML, like Gecko) Version/18.2 Safari/605.1.15")
# curl follows redirects to FTP and other protocols by default. Links from pages may only go to the web.
WEB_ONLY = ["--proto", "=https", "--proto-redir", "=http,https"]
# What `file --mime-type` says, and the extension to save it with.
EXTENSIONS = {"image/jpeg": ".jpg", "image/png": ".png", "image/webp": ".webp", "image/gif": ".gif",
              "image/avif": ".avif", "video/mp4": ".mp4", "video/quicktime": ".mov",
              "video/webm": ".webm", "video/x-m4v": ".m4v", "video/x-matroska": ".mkv"}


def split_page(url):
    """capture.js adds the page a picture was on as #grabbit-from=<page>. Fragments never reach
    servers, so it is only for Grabbit. Returns (the link without it, the page or None)."""
    link, found, page = url.partition(FROM_PAGE)
    page = unquote(page) if found else ""
    # fullmatch, not match with $: $ also matches before a final newline (%0A), which would end
    # up in the Referer header.
    return link, (page if re.fullmatch(r"https?://\S+", page) else None)


# This Mac and the local network. A page decides which link Grabbit gets, so without this check it
# could make Grabbit fetch from a router or a local server. Not 100.64/10 or 198.18/15: VPNs and
# proxies (Tailscale, Surge, Clash) give public sites addresses there.
LOCAL_NETWORKS = [ipaddress.ip_network(n) for n in (
    "0.0.0.0/8", "10.0.0.0/8", "127.0.0.0/8", "169.254.0.0/16", "172.16.0.0/12", "192.168.0.0/16",
    "::/128", "::1/128", "fc00::/7", "fe80::/10")]


def is_local(host):
    """True if the host is this Mac or on the local network, by name, by address, or by what the
    name resolves to. A name that doesn't resolve isn't local: the download fails on its own."""
    host = (host or "").lower().rstrip(".")
    if not host:
        return False
    if host == "localhost" or host.endswith((".localhost", ".local")):
        return True
    found = set()
    try:
        # curl reads 0177.0.0.1 as octal, like inet_aton does. getaddrinfo reads it as decimal.
        found.add(socket.inet_ntoa(socket.inet_aton(host)))
    except (OSError, ValueError):
        pass
    try:
        found |= {info[4][0] for info in socket.getaddrinfo(host, 443, proto=socket.IPPROTO_TCP)}
    except (OSError, UnicodeError, ValueError):
        pass
    for text in found:
        address = ipaddress.ip_address(text.split("%")[0])
        address = getattr(address, "ipv4_mapped", None) or address
        if any(address in network for network in LOCAL_NETWORKS):
            return True
    return False


def media_kind(path, content_type=None):
    """"image", "video" or None, from the file name, or else from what the server said it is."""
    extension = os.path.splitext(path.lower())[1]
    if extension in GENERIC_IMAGE:
        return "image"
    if extension in GENERIC_VIDEO:
        return "video"
    kind = (content_type or "").split("/")[0]
    return kind if kind in ("image", "video") else None


def generic(url, content_type=None):
    """Any https link no site file knows. Returns a post like parse() does, or None.
    A picture or video file is downloaded as it is. Anything else is a page, for yt-dlp to try.
    content_type is what the server says the link is, for links whose name doesn't tell."""
    link, page = split_page(url)
    u = urlsplit(link)
    if u.scheme != "https" or not u.hostname:
        return None
    bare = link.split("#")[0]
    host = (page and urlsplit(page).hostname) or u.hostname
    kind = media_kind(u.path, content_type)
    return {
        "site": {"name": HOST_PREFIX.sub("", host.lower()), "key": "Web", "download": {
            "videoArgs": (["--referer", page] if page else []) + ["--playlist-items", "1"],
            "compatibleArgs": ["-S", "vcodec:h264,res,acodec:m4a"]}},
        "key": "Web_" + hashlib.sha256(bare.encode()).hexdigest()[:16],
        "source": page or link,  # Saved as where the file came from.
        "media": link,
        "larger": larger(link),
        "referer": page,
        "video_url": link,
        "methods": {"image": ["file"], "video": ["file", "video"]}.get(kind, ["video"]),
    }


def content_type(url, referer=None):
    """What the server says a link is, like "image/jpeg", or "". Asks for the headers, then
    for the first byte, since some servers don't answer the first question."""
    base = (["/usr/bin/curl", "-q", "-sL", "--max-time", "10", "-A", USER_AGENT] + WEB_ONLY
            + (["-e", referer] if referer else []) + ["-o", "/dev/null", "-w", "%{http_code} %{content_type}"])
    for ask in (["-I"], ["-r", "0-0"]):
        try:
            out = subprocess.run(base + ask + [url], capture_output=True, text=True, timeout=15).stdout
        except (OSError, subprocess.SubprocessError):
            return ""
        code, _, kind = out.partition(" ")
        if code.isdigit() and int(code) < 400 and kind.strip():
            return kind.split(";")[0].strip().lower()
    return ""


def larger(link):
    """Bigger versions of a picture link that image hosts are known to keep, best first.
    Pinterest serves thumbnails like /474x/…; the same path under /originals/ is the full picture."""
    u = urlsplit(link)
    if u.hostname == "i.pinimg.com":
        m = re.match(r"/(?:\d+x\d*|\d+x)/(.+)$", u.path)
        if m:
            return [f"https://i.pinimg.com/originals/{m[1]}"]
    return []


# A page's own picture, for links that lead to a page about a picture rather than to the file,
# like Wikimedia's File: pages. Most sites name it for link previews.
PAGE_PICTURE = re.compile(
    r"""<meta[^>]+(?:property|name)=["'](?:og:image(?::secure_url)?|twitter:image)["'][^>]*?content=["']([^"']+)"""
    r"""|<meta[^>]+content=["']([^"']+)["'][^>]*?(?:property|name)=["'](?:og:image|twitter:image)["']""", re.I)


def page_picture(path, base):
    """The https picture a downloaded web page names for previews, or None."""
    try:
        text = Path(path).read_bytes()[:500_000].decode(errors="replace")
    except OSError:
        return None
    m = PAGE_PICTURE.search(text)
    if not m:
        return None
    found = urljoin(base, html.unescape(m[1] or m[2]))
    u = urlsplit(found)
    return found if u.scheme == "https" and u.hostname and not is_local(u.hostname) else None


def generic_post(url):
    """generic(), asking the server what the link is when its name doesn't say."""
    post = generic(url)
    if post and post["methods"] == ["video"]:
        post = generic(url, content_type(post["media"], post["referer"]))
    return post


def media_file(path):
    kind = subprocess.check_output(["file", "-b", "--mime-type", str(path)]).decode().strip()
    return kind in EXTENSIONS


def name_by_type(folder):
    """Gives downloaded files the extension of what they really are. Removes anything that is
    not a picture or video, like the web page a server sends instead of the file."""
    for path in list(folder.glob("*")):
        kind = subprocess.check_output(["file", "-b", "--mime-type", str(path)]).decode().strip()
        if kind in EXTENSIONS:
            path.rename(path.with_suffix(EXTENSIONS[kind]))
        else:
            path.unlink()


# ---------------------------------------------------------------- tools

def tool(name):
    for folder in (SUPPORT / "bin", HERE / "bin"):
        p = folder / name
        if p.is_file() and os.access(p, os.X_OK):
            return str(p)
    return shutil.which(name)


def package_command(package, program):
    """Runs a Python package from the updated copies in Application Support, then the copy inside
    the app, then whatever is installed on the Mac (Homebrew and friends)."""
    for folder in (SUPPORT / "vendor", HERE / "vendor"):
        if (folder / package).is_dir():
            return [sys.executable, "-I", "-c",
                    f"import sys; sys.path.insert(0, sys.argv.pop(1)); from {package} import main; main()",
                    str(folder)]
    found = tool(program)
    return [found] if found else None


def gallery_command():
    return package_command("gallery_dl", "gallery-dl")


def ytdlp_command():
    return package_command("yt_dlp", "yt-dlp")


# ---------------------------------------------------------------- results

def result(ok, message, files=(), reason=None, page=None, site=None, account=None):
    """The one line of JSON the app reads. page is the post or page the files came from, site its
    name ("Instagram", or the host on other sites), account who posted it when the downloader
    said so. The app keeps them in its history."""
    return {"ok": ok, "message": message, "files": [str(f) for f in files], "reason": reason,
            "page": page, "site": site, "account": account}


# ---------------------------------------------------------------- progress and accounts

# Lines save.py writes on stderr while it works, for the app's menu bar. stdout stays one line of JSON.
PROGRESS = "GRABBIT-PROGRESS"
STAGE = "GRABBIT-STAGE"
# Asks yt-dlp for its progress on its own lines, as a plain number ("42.1", or "NA" when unknown).
PROGRESS_ARGS = ["--newline", "--progress-template", "download:" + PROGRESS + " %(progress._percent)s"]
# Who posted it, as yt-dlp knows it. Written into the temporary folder before the download starts.
ACCOUNT_FILE = "account.json"
ACCOUNT_ARGS = ["--print-to-file", "video:%(.{uploader_id,channel,uploader,creator})j", ACCOUNT_FILE]


def tell(kind, value=""):
    """One progress line for the app. Never fails the download."""
    try:
        print(f"{kind} {value}".strip(), file=sys.stderr, flush=True)
    except (OSError, ValueError):
        pass


def progress_values(text):
    """The percentages in downloader output, in order: "GRABBIT-PROGRESS 42.1" gives 42.1."""
    return [min(100.0, float(m)) for m in re.findall(PROGRESS + r"[ \t]+(\d+(?:\.\d+)?)", text)]


def with_extras(cmd, sub):
    """The downloader command with progress and account reporting added. yt-dlp (sub "v") prints
    its progress and the uploader. gallery-dl (sub "g") writes each file's metadata next to it."""
    if sub == "v" and cmd:
        return cmd[:-1] + PROGRESS_ARGS + ACCOUNT_ARGS + cmd[-1:]
    if sub == "g" and cmd:
        return cmd[:-1] + ["--write-metadata"] + cmd[-1:]
    return cmd


# Where downloaders keep the account, best first. A handle beats a display name.
ACCOUNT_KEYS = ("uploader_id", "channel", "uploader", "creator", "username", "author", "user",
                "pinner", "owner", "owners", "artist")


def account_in(meta):
    """The account in one downloader's metadata, or None. Skips numeric ids and YouTube channel ids,
    which mean nothing to people."""
    if not isinstance(meta, dict):
        return None
    for key in ACCOUNT_KEYS:
        value = meta.get(key)
        if isinstance(value, list):
            value = value[0] if value else None
        if isinstance(value, dict):
            value = value.get("username") or value.get("name") or value.get("nick")
        if not isinstance(value, str):
            continue
        value = " ".join(value.split())
        if (not value or value.isdigit() or value in ("NA", "[deleted]") or "://" in value
                or re.fullmatch(r"UC[\w-]{22}", value)):
            continue
        return value[:80]
    return None


def account_from(tmp, sub=None):
    """Read only the successful downloader's metadata, never a failed attempt's."""
    paths = [Path(tmp) / ACCOUNT_FILE] if sub in (None, "v") else []
    if sub in (None, "g"):
        paths.extend(sorted((Path(tmp) / "g").glob("*.json")))
    for path in paths:
        try:
            text = path.read_text(errors="replace") if path.stat().st_size < 5_000_000 else ""
        except OSError:
            continue
        # yt-dlp adds one line per video. gallery-dl writes one document per file.
        for doc in (text.splitlines() if path.name == ACCOUNT_FILE else [text]):
            try:
                found = account_in(json.loads(doc))
            except ValueError:
                continue
            if found:
                return found
    return None


# ---------------------------------------------------------------- file names

# How saved files are named. config.json "naming". The post's key is always followed by its number,
# so already_saved() finds a post whichever way it was named.
NAMINGS = {
    "date": "{date}_{key}_{n}",                   # 2026-12-21_Instagram_C0ffee_01.jpg
    "date-account": "{date}_@{account}_{key}_{n}",  # 2026-12-21_@natgeo_Instagram_C0ffee_01.jpg
    "account-date": "@{account}_{date}_{key}_{n}",  # @natgeo_2026-12-21_Instagram_C0ffee_01.jpg
}


def account_tag(account):
    """An account as a short, plain part of a file name: natgeo, Rick_Astley. None if nothing is left."""
    if not account:
        return None
    text = str(account).strip()
    text = re.sub(r"^(?:@|u/)", "", text)
    for a, b in (("æ", "ae"), ("Æ", "AE"), ("ø", "o"), ("Ø", "O"), ("å", "a"), ("Å", "A"), ("ß", "ss")):
        text = text.replace(a, b)
    text = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode()
    text = re.sub(r"[^A-Za-z0-9.-]+", "_", text).strip("._-")
    return text[:40].strip("._-") or None


def file_stem(key, number, account=None, naming="date", date=None):
    """The name of a saved file without its extension."""
    tag = account_tag(account)
    template = NAMINGS.get(naming, NAMINGS["date"]) if tag and isinstance(naming, str) else NAMINGS["date"]
    return template.format(date=date or day(), account=tag, key=key, n=f"{number:02}")


def already_saved(folder, key):
    """Files of this post already in the folder, under any naming."""
    pattern = re.compile(r"(?:\d{4}-\d{2}-\d{2}_(?:@.+_)?|@.+_\d{4}-\d{2}-\d{2}_)"
                         + re.escape(key) + r"_\d{2,}\.[A-Za-z0-9]+")

    def matches(path):
        if not pattern.fullmatch(path.name):
            return False
        # A date-account name can have two possible post keys: @name_IG_abc_IG_xyz.
        # Only in that case, consult the source link we wrote for Finder.
        prefix = path.name.rsplit("_" + key + "_", 1)[0]
        if "_@" not in prefix:
            return True
        markers = {"_" + rule.get("key", site["key"]) + "_" for site in SITES for rule in site["rules"]}
        earlier = any(marker in prefix + "_" for marker in markers)
        if not earlier and not any(marker in key for marker in markers):
            return True
        try:
            raw = subprocess.check_output(["/usr/bin/xattr", "-px", "com.apple.metadata:kMDItemWhereFroms",
                                           str(path)], stderr=subprocess.DEVNULL)
            source = plistlib.loads(bytes.fromhex(raw.decode()))[0]
            original = parse(source) if isinstance(source, str) else None
            if original:
                return original["key"] == key
        except (OSError, subprocess.SubprocessError, ValueError, plistlib.InvalidFileException,
                IndexError, KeyError, TypeError):
            pass
        # Without metadata, prefer the longest plausible post key.
        return not earlier

    return sorted(p for p in folder.glob("*_" + key + "_*.*")
                  if p.suffix.lower() in MEDIA and p.is_file() and p.stat().st_size and matches(p))


# Why a download failed, from what the downloader printed. The first match wins.
FAILURES = [
    ("drm", r"DRM", "This video is DRM protected, so it can't be downloaded."),
    ("ffmpeg", r"ffmpeg (?:is )?not found|ffprobe and ffmpeg|ffmpeg.*not installed",
     "ffmpeg is missing. Install it with: brew install ffmpeg"),
    ("cookies", r"cookies database|failed to decrypt|keyring|could not copy .*cookie",
     "Grabbit couldn't read your login from the browser. Try again and click Always Allow, or pick another browser in Settings."),
    ("login", r"\b401\b|unauthorized|\blog ?in\b|logged.in|sign in|authentication|cookies|age.restricted|confirm your age",
     "This post needs a login. In Grabbit's settings, pick the browser you're logged in with."),
    ("private", r"private|members only|only available to|not available in your",
     "This post is private or not available to you."),
    ("missing", r"\b404\b|not found|no longer available|has been removed|does not exist|deleted|unavailable",
     "The post is gone or unavailable."),
    ("ratelimit", r"\b429\b|rate.?limit|too many requests",
     "The site is limiting requests. Try again in a few minutes."),
    ("network", r"timed out|temporary failure|network is unreachable|connection (?:refused|reset|error)|"
                r"getaddrinfo|name or service|\bssl\b",
     "Could not reach the site. Check your connection."),
    ("toolarge", r"Maximum file size exceeded", "The file is larger than 2 GB."),
    ("unsupported", r"Unsupported URL", "Found nothing to save here. Point at a picture or a video."),
]


def explain(errors, missing_tools):
    text = "\n".join(errors)
    for reason, pattern, message in FAILURES:
        if re.search(pattern, text, re.I):
            return reason, message
    if missing_tools:
        name = missing_tools[0]
        return "tool", f"{name} is missing. Open Settings to see how to install it."
    return "failed", "Could not download this post."


# ---------------------------------------------------------------- downloading

def publish(path, dest, url=None):
    if url:
        subprocess.run(["/usr/bin/xattr", "-wx", "com.apple.metadata:kMDItemWhereFroms",
                        plistlib.dumps([url], fmt=plistlib.FMT_BINARY).hex(), str(path)])
    # Finder sorts by modification date. Downloaders may have kept the server's date.
    os.utime(path, None)
    try:
        os.link(path, dest)  # Never replaces a file that is already there.
    except FileExistsError:
        pass
    except OSError:
        # exFAT and FAT drives and most network shares have no hard links. Move the file instead.
        # The temporary folder is inside the save folder, so this is a rename on the same drive.
        if not os.path.lexists(dest):
            os.rename(path, dest)


@contextmanager
def defer_stop(committing=False):
    """Finish a short critical section before acting on Cancel."""
    if signal.getsignal(signal.SIGTERM) != stop:
        yield
        return
    pending = False

    def later(signum, frame):
        nonlocal pending
        pending = True

    signal.signal(signal.SIGTERM, later)
    try:
        yield
    finally:
        signal.signal(signal.SIGTERM, stop)
    if pending and not committing:
        raise Stopped()


@contextmanager
def downloader(cmd, tmp, out, errors):
    # SIGTERM during Popen must not strand the downloader before we know its process group.
    proc = None
    try:
        with defer_stop():
            proc = subprocess.Popen(cmd, cwd=tmp, stdout=out, stderr=errors, start_new_session=True)
        yield proc
    finally:
        if proc is not None and proc.poll() is None:
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            proc.wait()


def run_download(cmd, tmp, deadline):
    """Runs one downloader. Returns (exit code, new deadline, error output).
    The deadline moves forward whenever a file grows, so slow but steady downloads finish.
    Progress the downloader prints on stdout is passed on to the app (see tell())."""
    if time.monotonic() >= deadline:
        raise subprocess.TimeoutExpired(cmd, IDLE_SECONDS)
    sizes = {}
    with tempfile.TemporaryFile() as errors, tempfile.TemporaryFile() as out, downloader(cmd, tmp, out, errors) as proc:
        read, partial, shown = 0, b"", None

        def output():
            errors.seek(0)
            return errors.read()[-4000:].decode(errors="replace")

        def progress():
            # Only whole lines, and only when the whole percent changes, so the app isn't flooded.
            # pread, not seek and read: the downloader writes through the same file offset.
            nonlocal read, partial, shown
            chunk = os.pread(out.fileno(), 1 << 20, read)
            read += len(chunk)
            lines = (partial + chunk).split(b"\n")
            partial = lines.pop()[-1000:]
            for value in progress_values(b"\n".join(lines).decode(errors="replace")):
                if int(value) != shown:
                    shown = int(value)
                    tell(PROGRESS, f"{value:.1f}")

        while True:
            for folder, _, files in os.walk(tmp):
                for name in files:
                    try:
                        stat = os.stat(os.path.join(folder, name))
                    except FileNotFoundError:
                        continue  # The downloader may have moved a finished part file.
                    if stat.st_size > sizes.get(stat.st_ino, 0):
                        sizes[stat.st_ino] = stat.st_size
                        deadline = time.monotonic() + IDLE_SECONDS
            progress()
            if proc.poll() is not None:
                progress()
                return proc.returncode, deadline, output()
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise subprocess.TimeoutExpired(cmd, IDLE_SECONDS, stderr=output().encode())
            try:
                proc.wait(timeout=min(0.25, remaining))
            except subprocess.TimeoutExpired:
                pass


def fingerprint(path):
    # Compare decoded pixels and unchanged audio packets, regardless of container.
    return subprocess.check_output([
        "ffmpeg", "-nostdin", "-v", "error", "-xerror", "-noautorotate", "-i", str(path),
        "-map", "0:v:0", "-map", "0:a?", "-c:a", "copy", "-fps_mode", "passthrough",
        "-f", "streamhash", "-"])


def codec_from_ffmpeg(text):
    """The codec of the first video stream, from what `ffmpeg -i` prints."""
    m = re.search(r"Stream #\S+.*?: Video: (\w+)", text)
    return m[1] if m else ""


def video_codec(path):
    # The app doesn't carry ffprobe (it's as big as ffmpeg), so ffmpeg answers when it's missing.
    if shutil.which("ffprobe"):
        return subprocess.check_output([
            "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
            "stream=codec_name", "-of", "csv=p=0", str(path)]).decode().strip()
    run = subprocess.run(["ffmpeg", "-nostdin", "-hide_banner", "-i", str(path)],
                         capture_output=True, text=True, errors="replace")
    return codec_from_ffmpeg(run.stderr)


def needs_conversion(path):
    if path.suffix.lower() not in {".mp4", ".mov", ".m4v", ".webm", ".mkv"}:
        return False
    try:
        return video_codec(path) == "vp9"
    except FileNotFoundError:
        return False  # No ffmpeg. Keep the file as it came, rather than lose it.


def lossless_copy(path, target):
    subprocess.run([
        "ffmpeg", "-nostdin", "-n", "-v", "error", "-xerror", "-noautorotate", "-i", str(path),
        "-map", "0:v:0", "-map", "0:a?", "-c:v", "libx264", "-crf", "0",
        "-preset", "fast", "-threads", "6", "-fps_mode", "passthrough",
        "-enc_time_base:v", "demux", "-c:a", "copy", "-movflags", "+faststart", str(target)
    ], check=True)
    if fingerprint(path) != fingerprint(target):
        raise OSError("Picture or audio differs from the original")


# Browsers yt-dlp and gallery-dl can read cookies from.
COOKIE_BROWSERS = {"aside", "chrome", "safari", "firefox", "brave", "edge", "vivaldi", "chromium", "opera"}


# Where each browser keeps its cookies, under the home folder.
COOKIE_STORES = {
    "aside": ["Library/Application Support/Aside/*/Cookies",
              "Library/Application Support/Aside/*/Network/Cookies"],
    "chrome": ["Library/Application Support/Google/Chrome/*/Cookies",
               "Library/Application Support/Google/Chrome/*/Network/Cookies"],
    "chromium": ["Library/Application Support/Chromium/*/Cookies",
                 "Library/Application Support/Chromium/*/Network/Cookies"],
    "brave": ["Library/Application Support/BraveSoftware/Brave-Browser/*/Cookies",
              "Library/Application Support/BraveSoftware/Brave-Browser/*/Network/Cookies"],
    "edge": ["Library/Application Support/Microsoft Edge/*/Cookies",
             "Library/Application Support/Microsoft Edge/*/Network/Cookies"],
    "vivaldi": ["Library/Application Support/Vivaldi/*/Cookies",
                "Library/Application Support/Vivaldi/*/Network/Cookies"],
    "opera": ["Library/Application Support/com.operasoftware.Opera/Cookies",
              "Library/Application Support/com.operasoftware.Opera/Network/Cookies"],
    "firefox": ["Library/Application Support/Firefox/Profiles/*/cookies.sqlite"],
    "safari": ["Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies",
               "Library/Cookies/Cookies.binarycookies"],
}


def has_cookies(browser):
    home = Path.home()
    return any(next(home.glob(pattern), None) for pattern in COOKIE_STORES.get(browser, []))


# Why the login couldn't be read this time, for explain().
cookie_problem = None


def cookie_args(config, tmp=None, url=""):
    """Borrow the login from a browser's cookies, only when the user chose one in Settings.
    Reading them can make macOS ask for Keychain access, so this is never on by default.
    A browser that isn't on this Mac is skipped: asking for it would fail every download."""
    global cookie_problem
    browser = str(config.get("cookiesFrom") or "").lower()
    if browser not in COOKIE_BROWSERS or not has_cookies(browser):
        return []
    if browser != "aside":
        return ["--cookies-from-browser", browser]
    if tmp is None:
        return []
    try:
        # Not in the save folder, which may sync to the cloud. Readable only by you, gone on exit.
        handle, name = tempfile.mkstemp(prefix="grabbit-cookies-", suffix=".txt")
        os.close(handle)
        atexit.register(lambda: os.path.exists(name) and os.unlink(name))
        return ["--cookies", aside_cookies(Path(name), url)]
    except Exception as e:  # Keychain refused, locked database, a change in Aside
        cookie_problem = f"Could not read Aside cookies: failed to decrypt ({type(e).__name__})"
        return []


def site_domain(url):
    """instagram.com for https://www.instagram.com/p/…, so only that site's cookies are copied."""
    parts = (urlsplit(url).hostname or "").lower().split(".")
    keep = 3 if len(parts) > 2 and parts[-2] in {"co", "com", "org", "net", "ac", "gov"} else 2
    return ".".join(parts[-keep:])


def aside_cookies(path, url):
    """Aside keeps its login like Chrome does, but under its own name, which yt-dlp and gallery-dl
    don't know. Copies the cookies for this one site into a cookies.txt they can both read."""
    for folder in (SUPPORT / "vendor", HERE / "vendor"):
        if (folder / "yt_dlp").is_dir():
            sys.path.insert(0, str(folder))
            break
    from yt_dlp import cookies as browser_cookies
    known = browser_cookies._get_chromium_based_browser_settings

    def settings(name):
        if name == "aside":
            return {"browser_dir": str(Path.home() / "Library/Application Support/Aside"),
                    "keyring_name": "Aside", "supports_profiles": True}
        return known(name)

    browser_cookies._get_chromium_based_browser_settings = settings
    browser_cookies.CHROMIUM_BASED_BROWSERS = set(browser_cookies.CHROMIUM_BASED_BROWSERS) | {"aside"}
    jar = browser_cookies.extract_cookies_from_browser("aside", logger=browser_cookies.YDLLogger())
    domain = site_domain(url)
    out = browser_cookies.YoutubeDLCookieJar(str(path))
    for cookie in jar:
        host = cookie.domain.lstrip(".")
        if host == domain or host.endswith("." + domain):
            out.set_cookie(cookie)
    out.save(ignore_discard=True, ignore_expires=True)
    return str(path)


def file_command(link, referer, target):
    return (["/usr/bin/curl", "-q", "-fsSL", "--max-filesize", "2G", "-A", USER_AGENT]
            + WEB_ONLY + (["-e", referer] if referer else []) + ["-o", str(target), link])


def build_commands(post, tmp, config):
    cookies = None  # read once, and only for a tool that can use it
    """The downloaders to try, in order. Returns (commands, tools that are missing)."""
    download = post["site"].get("download", {})
    commands, missing = [], []
    for method in post["methods"]:
        if method == "direct":
            target = Path(tmp) / "img" / Path(post["source"]).name
            target.parent.mkdir()
            commands.append((["/usr/bin/curl", "-q", "-fsS", "-o", str(target), post["source"]], "img"))
        elif method == "file":
            # Any other site: one picture or video file. Named by what it is once it has arrived.
            target = Path(tmp) / "f" / "download"
            target.parent.mkdir(exist_ok=True)
            for link in post.get("larger", []) + [post["media"]]:
                commands.append((file_command(link, post.get("referer"), target), "f"))
        elif method == "gallery":
            base = gallery_command()
            if base is None:
                missing.append("gallery-dl")
                continue
            commands.append((base + ["--config-ignore", "-R", "1", "--http-timeout", "15"]
                             + (cookies := cookies if cookies is not None else cookie_args(config, tmp, post["source"]))
                             + ["-D", tmp + "/g", post["source"]], "g"))
        elif method == "video":
            ytdlp = ytdlp_command()
            if ytdlp is None:
                missing.append("yt-dlp")
                continue
            cookies = cookies if cookies is not None else cookie_args(config, tmp, post["source"])
            args = list(download.get("videoArgs", [])) + cookies
            if config.get("quality", "compatible") == "compatible":
                args += download.get("compatibleArgs", [])
            commands.append((ytdlp + ["--ignore-config", "--no-playlist", "--socket-timeout", "15",
                              "-R", "1", "--merge-output-format", "mp4",
                              "-o", tmp + "/v/%(autonumber)s.%(ext)s"] + args + [post["video_url"]], "v"))
    return commands, missing


def download(post):
    key, source, name = post["key"], post["source"], post["site"]["name"]
    about = {"page": source, "site": name}
    existing = already_saved(ROOT, key)
    if existing:
        return result(True, f"Already in {ROOT.name}", existing, **about)
    config = load_config()
    errors = []
    with tempfile.TemporaryDirectory(dir=ROOT, prefix=".grabbit-") as tmp:
        commands, missing = build_commands(post, tmp, config)
        deadline = time.monotonic() + IDLE_SECONDS
        for cmd, sub in commands:
            try:
                code, deadline, err = run_download(with_extras(cmd, sub), tmp, deadline)
                errors.append(err)
                # gallery-dl exits non-zero when one file of many fails. Keep what arrived.
                # Other tools can leave partial intermediate files, so they must succeed.
                if code and sub != "g":
                    continue
            except subprocess.TimeoutExpired as e:
                errors.append((e.stderr or b"").decode(errors="replace"))
                return result(False, f"No progress for {IDLE_SECONDS} seconds. Check your connection.",
                              reason="timeout", **about)
            except OSError:
                continue
            if sub == "f":
                found = Path(tmp) / sub / "download"
                picture = found.exists() and not media_file(found) and page_picture(found, cmd[-1])
                name_by_type(Path(tmp) / sub)
                if picture:
                    # The link led to a page about the picture. Fetch the picture that page names.
                    try:
                        code, deadline, err = run_download(file_command(picture, cmd[-1], found), tmp, deadline)
                        errors.append(err)
                        name_by_type(Path(tmp) / sub)
                    except (subprocess.TimeoutExpired, OSError):
                        pass
            files = sorted(p for p in (Path(tmp) / sub).glob("*") if p.is_file()
                           and p.suffix.lower() in MEDIA and p.stat().st_size > 0)
            if sub == "img" and files and not subprocess.check_output(
                    ["file", "-b", "--mime-type", str(files[0])]).startswith(b"image/"):
                continue
            if files:
                account = account_from(tmp, sub)
                # Convert the entire post first. Cancelling a later video must not leave an
                # incomplete post that looks like a duplicate on the next attempt.
                ready = []
                for i, p in enumerate(files, 1):
                    converted = Path(tmp) / f"converted-{i}.mp4"
                    if needs_conversion(p):
                        tell(STAGE, "convert")
                        lossless_copy(p, converted)
                        p = converted
                    ready.append(p)
                saved = []
                number = 0
                with defer_stop(committing=True):
                    for p in ready:
                        # On a case-insensitive volume, IG_Abc and IG_abc can collide.
                        while True:
                            number += 1
                            stem = file_stem(key, number, account, config.get("naming", "date"))
                            dest = ROOT / (stem + p.suffix.lower())
                            if not os.path.lexists(dest):
                                break
                        publish(p, dest, source)
                        saved.append(dest)
                return result(True, f"Saved {len(saved)} from {name} to {ROOT.name}", saved,
                              account=account, **about)
    if cookie_problem:
        errors.insert(0, cookie_problem)
    reason, message = explain(errors, missing)
    return result(False, message, reason=reason, **about)


def save_link(url):
    try:
        post = parse(url)
        if not post and is_local(urlsplit(split_page(url)[0]).hostname):
            return result(False, "Grabbit only saves from the web, not from this Mac or your local network.",
                          reason="local")
        post = post or generic_post(url)
    except ValueError:
        return result(False, "That is not a valid link.", reason="invalid")
    if not post:
        return result(False, "Grabbit doesn't support this link yet. Copy it from the post itself.",
                      reason="unsupported")
    try:
        return download(post)
    except FileNotFoundError as e:
        if "ff" in str(e):
            return result(False, "ffmpeg is missing. Install it with: brew install ffmpeg", reason="ffmpeg")
        return result(False, "Could not download this post.", reason="failed")
    except (OSError, subprocess.SubprocessError):
        return result(False, "Could not download this post.", reason="failed")


def save_image(data):
    key = hashlib.sha256(data).hexdigest()[:20]
    existing = list(ROOT.glob("*_Image_" + key + ".png"))
    if existing:
        return result(True, f"Already in {ROOT.name}", existing)
    dest = ROOT / f"{day()}_Image_{key}.png"
    # Not NamedTemporaryFile: publish() may move the file away, and Python 3.9 then fails to delete it.
    handle, name = tempfile.mkstemp(dir=ROOT, prefix=".image-")
    try:
        with os.fdopen(handle, "wb") as f:
            f.write(data)
        os.chmod(name, 0o644)  # mkstemp makes it readable only by you, unlike other downloads.
        publish(name, dest)
    finally:
        if os.path.lexists(name):
            os.unlink(name)
    return result(True, f"Saved image to {ROOT.name}", [dest])


# ---------------------------------------------------------------- doctor and update

def version_of(cmd, flag="--version"):
    try:
        out = subprocess.run(cmd + [flag], capture_output=True, text=True, timeout=20)
        return out.stdout.strip().splitlines()[0] if out.returncode == 0 and out.stdout.strip() else None
    except (OSError, subprocess.SubprocessError):
        return None


def doctor():
    checks = []

    def add(name, version, fix):
        checks.append({"name": name, "ok": bool(version), "detail": version or "Not found", "fix": fix})

    add("Python", sys.version.split()[0] if sys.executable else None, "xcode-select --install")
    ytdlp = ytdlp_command()
    add("yt-dlp", version_of(ytdlp) if ytdlp else None, "brew install yt-dlp    (downloads video from YouTube, Vimeo, Reddit and other sites.)")
    gallery = gallery_command()
    add("gallery-dl", version_of(gallery) if gallery else None, "brew install gallery-dl    (downloads images from Instagram, X, Pinterest and Behance.)")
    ffmpeg = tool("ffmpeg")
    add("ffmpeg", (version_of([ffmpeg], "-version") or "").split(" Copyright")[0] if ffmpeg else None,
        "brew install ffmpeg    (joins video and audio. Needed for YouTube, Vimeo and Reddit videos.)")
    aside = Path.home() / ".local/bin/aside"
    add("Aside command-line tool", "Found" if aside.exists() else None,
        "Install Aside from its website. Needed for the hotkey. Saving copied links works without it.")
    return {"checks": checks}


@contextmanager
def tool_lock(mode):
    """Downloads can share the tools, but an update must not replace them mid-import."""
    SUPPORT.mkdir(parents=True, exist_ok=True)
    with (SUPPORT / "vendor.lock").open("a") as lock:
        fcntl.flock(lock, mode)
        yield


def update():
    """Updates the yt-dlp and gallery-dl that Grabbit carries, into Application Support.
    Installs into a new folder first, so a failed update leaves the working copy alone."""
    if not ((HERE / "vendor").is_dir() or (SUPPORT / "vendor").is_dir()):
        return result(True, "Your tools come from Homebrew. Update them with: brew upgrade yt-dlp gallery-dl")
    before = {name: version_of(cmd) for name, cmd in (("yt-dlp", ytdlp_command()), ("gallery-dl", gallery_command()))}
    SUPPORT.mkdir(parents=True, exist_ok=True)
    fresh = SUPPORT / "vendor.new"
    shutil.rmtree(fresh, ignore_errors=True)
    run = subprocess.run([sys.executable, "-I", "-m", "pip", "install", "--upgrade", "--quiet",
                          "--disable-pip-version-check", "--no-compile", "--target", str(fresh),
                          "yt-dlp", "yt-dlp-ejs", "mutagen", "certifi", "gallery-dl"],
                         capture_output=True, text=True, timeout=600)
    if run.returncode != 0 or not (fresh / "yt_dlp").is_dir() or not (fresh / "gallery_dl").is_dir():
        shutil.rmtree(fresh, ignore_errors=True)
        reason, message = explain([run.stderr], [])
        return result(False, "Update failed. " + (message if reason == "network" else "Try again later."),
                      reason="update")
    old = SUPPORT / "vendor.old"
    shutil.rmtree(old, ignore_errors=True)
    with tool_lock(fcntl.LOCK_EX), defer_stop():
        if (SUPPORT / "vendor").exists():
            (SUPPORT / "vendor").rename(old)
        fresh.rename(SUPPORT / "vendor")
    shutil.rmtree(old, ignore_errors=True)
    (SUPPORT / "last-update").write_text(str(int(time.time())))
    after = {name: version_of(cmd) for name, cmd in (("yt-dlp", ytdlp_command()), ("gallery-dl", gallery_command()))}
    changed = [f"{name} {after[name]}" for name in after if after[name] and after[name] != before.get(name)]
    return result(True, ("Updated " + ", ".join(changed) + ".") if changed else "The download tools are up to date.")


# ---------------------------------------------------------------- entry point

def main(mode, data=b""):
    if mode == "doctor":
        return doctor()
    if mode == "update":
        return update()
    ROOT.mkdir(parents=True, exist_ok=True)
    if mode == "png":
        return save_image(data)
    urls = re.findall(r'https://[^\s<>"]+', data.decode(errors="replace"))
    if len(urls) != 1:
        return result(False, "Copy one link at a time.", reason="invalid")
    return save_link(trim(urls[0]))


def trim(url):
    """Drops the full stop, comma or closing bracket of the sentence a link was copied from, but
    keeps a ")" that belongs to the link, like in https://en.wikipedia.org/wiki/Mercury_(planet)."""
    while url and url[-1] in ".,)":
        if url[-1] == ")" and url.count("(") >= url.count(")"):
            break
        url = url[:-1]
    return url


class Stopped(Exception):
    """The app stopped this run (SIGTERM), because it took too long."""


def stop(signum, frame):
    # Python would otherwise die on the spot, leaving yt-dlp and ffmpeg running in their own
    # process groups and the temporary folder in the save folder. Raising runs the clean-up.
    raise Stopped()


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, stop)
    try:
        mode = sys.argv[1]
        # The app snapshots Save To when a grab joins the queue. Older callers use config.json.
        if mode in ("url", "png") and len(sys.argv) == 3:
            ROOT = Path(sys.argv[2])
        with tool_lock(fcntl.LOCK_SH) if mode in ("url", "doctor") else nullcontext():
            out = main(mode, sys.stdin.buffer.read() if mode in ("url", "png") else b"")
    except Stopped:
        out = result(False, "This took too long, so Grabbit stopped it.", reason="stopped")
    except OSError as e:
        out = result(False, "Could not save. Check that Grabbit may use the save folder.", reason="folder")
    print(json.dumps(out))
