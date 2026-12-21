import datetime
import hashlib
import json
import os
import plistlib
import re
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from urllib.parse import urlsplit

def _mappe():
    try:
        config = json.loads((Path.home() / "Library/Application Support/Grabbit/config.json").read_text())
        return Path(os.path.expanduser(config["mappe"]))
    except (OSError, ValueError, KeyError, TypeError):
        return Path.home() / "Documents/Grabbit"


ROOT = _mappe()
DAY = datetime.date.today().isoformat()
os.environ["PATH"] = "/opt/homebrew/bin:/usr/bin:/bin"
MEDIA = {".jpg", ".jpeg", ".webp", ".png", ".gif", ".avif", ".mp4", ".webm", ".mov", ".mkv", ".m4v"}


def post(url):
    u = urlsplit(url)
    host = re.sub(r"^(www|mobile|old|new|m)\.", "", u.netloc.lower())
    if u.scheme != "https":
        return
    if host == "instagram.com":
        m = re.fullmatch(r"/(?:[\w.]+/)?(p|reels?|tv)/([\w-]+)/?", u.path)
        if m:
            return "IG_" + m[2], "https://www.instagram.com/p/" + m[2] + "/"
    if host in ("x.com", "twitter.com"):
        m = re.fullmatch(r"/(\w+|i/web)/status/(\d+)(?:/(?:photo|video)/\d+)?/?", u.path)
        if m:
            return "X_" + m[2], f"https://x.com/{m[1]}/status/{m[2]}"
    if host in ("vimeo.com", "player.vimeo.com"):
        m = re.fullmatch(r"/(?:video/|channels/[\w-]+/|groups/[\w-]+/videos/|album/\d+/video/|ondemand/[\w-]+/)?(\d{6,})(?:/([0-9a-f]{8,}))?/?", u.path)
        if m:
            return "VM_" + m[1], "https://vimeo.com/" + m[1] + ("/" + m[2] if m[2] else "")
    if host in ("youtube.com", "youtu.be"):
        if host == "youtu.be":
            m = re.fullmatch(r"/([\w-]{11})", u.path)
        elif u.path == "/watch":
            m = re.fullmatch(r"v=([\w-]{11})(?:&.*)?", u.query) or re.search(r"(?:^|&)v=([\w-]{11})(?:&|$)", u.query)
        else:
            m = re.fullmatch(r"/(?:shorts|live)/([\w-]{11})/?", u.path)
        if m:
            return "YT_" + m[1], "https://www.youtube.com/watch?v=" + m[1]
    if u.netloc == "i.redd.it" and re.fullmatch(r"/[a-zA-Z0-9_-]+\.(?:jpg|jpeg|webp|png|gif)", u.path):
        return "RedditImg_" + Path(u.path).stem, "https://i.redd.it" + u.path
    if host in ("reddit.com", "redd.it"):
        pattern = r"/([a-z0-9]+)/?" if host == "redd.it" else r"/(?:(?:r/\w+/)?comments|gallery)/([a-z0-9]+)(?:/.*)?"
        m = re.fullmatch(pattern, u.path)
        if m:
            return "Reddit_" + m[1], "https://www.reddit.com/comments/" + m[1] + "/"
        if host == "reddit.com" and re.fullmatch(r"/r/\w+/s/\w+/?", u.path):
            return "Reddit_" + u.path.strip("/").split("/")[-1], "https://www.reddit.com" + u.path


def publish(path, dest, url=None):
    if url:
        subprocess.run(["/usr/bin/xattr", "-wx", "com.apple.metadata:kMDItemWhereFroms",
                        plistlib.dumps([url], fmt=plistlib.FMT_BINARY).hex(), str(path)])
    # Finder sorterer på endringsdato. Nedlasterne kan ha beholdt datoen fra serveren.
    os.utime(path, None)
    try:
        os.link(path, dest)
    except FileExistsError:
        pass


def missing(key, source):
    return "Nedlasting feilet."


def save(url):
    try:
        parsed = post(url)
    except ValueError:
        return "Ugyldig lenke."
    if not parsed:
        return "Ukjent lenke. Kopier fra selve innlegget."
    key, source = parsed
    try:
        result = download(key, source)
    except (OSError, subprocess.SubprocessError):
        return missing(key, source)
    return result


IDLE_SECONDS = 15


def run_download(cmd, tmp, deadline):
    # Begge metodene deler frist. Følg også delfiler og sammenslåing av lyd og video.
    if time.monotonic() >= deadline:
        raise subprocess.TimeoutExpired(cmd, IDLE_SECONDS)
    sizes = {}
    with subprocess.Popen(cmd, cwd=tmp, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                          start_new_session=True) as proc:
        try:
            while True:
                for folder, _, files in os.walk(tmp):
                    for name in files:
                        try:
                            stat = os.stat(os.path.join(folder, name))
                        except FileNotFoundError:
                            continue  # Nedlasteren kan ha flyttet en ferdig delfil.
                        if stat.st_size > sizes.get(stat.st_ino, 0):
                            sizes[stat.st_ino] = stat.st_size
                            deadline = time.monotonic() + IDLE_SECONDS
                if proc.poll() is not None:
                    return proc.returncode, deadline
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise subprocess.TimeoutExpired(cmd, IDLE_SECONDS)
                try:
                    proc.wait(timeout=min(0.25, remaining))
                except subprocess.TimeoutExpired:
                    pass
        finally:
            if proc.poll() is None:
                try:
                    os.killpg(proc.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass


def fingerprint(path):
    # Sammenlign dekodede piksler og uendrede lydpakker, uavhengig av container.
    return subprocess.check_output([
        "ffmpeg", "-nostdin", "-v", "error", "-xerror", "-noautorotate", "-i", str(path),
        "-map", "0:v:0", "-map", "0:a?", "-c:a", "copy", "-fps_mode", "passthrough",
        "-f", "streamhash", "-"])


def needs_conversion(path):
    if path.suffix.lower() not in {".mp4", ".mov", ".m4v", ".webm", ".mkv"}:
        return False
    codec = subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
        "stream=codec_name", "-of", "csv=p=0", str(path)]).strip()
    return codec == b"vp9"


def lossless_copy(path, target):
    subprocess.run([
        "ffmpeg", "-nostdin", "-n", "-v", "error", "-xerror", "-noautorotate", "-i", str(path),
        "-map", "0:v:0", "-map", "0:a?", "-c:v", "libx264", "-crf", "0",
        "-preset", "fast", "-threads", "6", "-fps_mode", "passthrough",
        "-enc_time_base:v", "demux", "-c:a", "copy", "-movflags", "+faststart", str(target)
    ], check=True)
    if fingerprint(path) != fingerprint(target):
        raise OSError("Bilde eller lyd avviker fra originalen")


def download(key, source):
    if any(p.is_file() and p.suffix.lower() in MEDIA and p.stat().st_size
           for p in ROOT.glob("????-??-??_" + key + "_*.*")):
        return f"Finnes allerede i {ROOT.name}"
    with tempfile.TemporaryDirectory(dir=ROOT, prefix=".stil-") as tmp:
        gallery_dl = next((p for p in (Path.home() / ".local/bin/gallery-dl", Path("/opt/homebrew/bin/gallery-dl"))
                           if p.exists()), Path("gallery-dl"))
        gallery = [str(gallery_dl), "--config-ignore",
                   "-R", "1", "--http-timeout", "15", "-D", tmp + "/g", source]
        video = ["yt-dlp", "--ignore-config", "--no-playlist", "--socket-timeout", "15",
                 "-R", "1", "--merge-output-format", "mp4", "-o", tmp + "/v/%(autonumber)s.%(ext)s", source]
        commands = [(gallery, "g"), (video, "v")]
        if key.startswith("RedditImg_"):
            target = Path(tmp) / "img" / Path(source).name
            target.parent.mkdir()
            commands = [(["/usr/bin/curl", "-q", "-fsS",
                          "-o", str(target), source], "img")]
        elif key.startswith(("Reddit", "YT_", "VM_")):
            commands.reverse()
            if key.startswith("YT_"):
                # H.264 opptil 1080p åpnes i Premiere uten konvertering.
                video[1:1] = ["-S", "vcodec:h264,res,acodec:m4a"]
        if key.startswith("VM_"):
            # Vimeo-siden krever pålogging. Spilleren fungerer med Vimeo som referanse.
            vid, _, code = source.removeprefix("https://vimeo.com/").partition("/")
            video[-1] = "https://player.vimeo.com/video/" + vid + ("?h=" + code if code else "")
            video[1:1] = ["--referer", "https://vimeo.com/"]
        deadline = time.monotonic() + IDLE_SECONDS
        for cmd, sub in commands:
            try:
                code, deadline = run_download(cmd, tmp, deadline)
                if code:
                    continue
            except subprocess.TimeoutExpired:
                break
            except OSError:
                continue
            files = sorted(p for p in (Path(tmp) / sub).glob("*") if p.is_file()
                           and p.suffix.lower() in MEDIA and p.stat().st_size > 0)
            if sub == "img" and files and not subprocess.check_output(
                    ["file", "-b", "--mime-type", str(files[0])]).startswith(b"image/"):
                continue
            if files:
                ready = []
                for i, p in enumerate(files, 1):
                    stem = f"{DAY}_{key}_{i:02}"
                    converted = Path(tmp) / f"{stem}.mp4"
                    if needs_conversion(p):
                        lossless_copy(p, converted)
                        p = converted
                    ready.append((p, ROOT / (stem + p.suffix.lower())))
                for path, dest in ready:
                    publish(path, dest, source)
                return f"Lagret {len(files)} i {ROOT.name}"
    return missing(key, source)


def main(mode, data):
    ROOT.mkdir(exist_ok=True)
    if mode == "png":
        key = hashlib.sha256(data).hexdigest()[:20]
        if any(ROOT.glob("*_Bilde_" + key + ".png")):
            return f"Finnes allerede i {ROOT.name}"
        with tempfile.NamedTemporaryFile(dir=ROOT, prefix=".bilde-") as f:
            f.write(data)
            f.flush()
            publish(f.name, ROOT / f"{DAY}_Bilde_{key}.png")
        return f"Lagret bilde i {ROOT.name}"
    urls = re.findall(r'https://[^\s<>"]+', data.decode())
    if len(urls) != 1:
        return "Kopier én innleggslenke om gangen"
    return save(urls[0].rstrip(".,)"))


if __name__ == "__main__":
    print(main(sys.argv[1], sys.stdin.buffer.read()))
