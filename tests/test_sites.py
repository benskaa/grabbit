"""Run with: python3 -m unittest discover -s tests"""
import importlib.util
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("save", ROOT / "save.py")
save = importlib.util.module_from_spec(spec)
spec.loader.exec_module(save)
CASES = json.loads((ROOT / "tests/urls.json").read_text())


class Sites(unittest.TestCase):
    def test_urls(self):
        for case in CASES:
            with self.subTest(url=case["url"]):
                post = save.parse(case["url"])
                if case["key"] is None:
                    self.assertIsNone(post)
                else:
                    self.assertIsNotNone(post)
                    self.assertEqual(post["key"], case["key"])
                    self.assertEqual(post["source"], case["canonical"])

    def test_canonical_links_are_recognised_again(self):
        for case in CASES:
            if case["key"] is None:
                continue
            with self.subTest(url=case["url"]):
                again = save.parse(case["canonical"])
                self.assertIsNotNone(again)
                self.assertEqual(again["key"], case["key"])
                self.assertEqual(again["source"], case["canonical"])

    def test_site_files(self):
        files = sorted((ROOT / "sites").glob("*.json"))
        self.assertTrue(files)
        for path in files:
            with self.subTest(site=path.name):
                site = json.loads(path.read_text())
                self.assertTrue(site["name"] and site["key"] and site["rules"])
                for rule in site["rules"]:
                    for field in ("host", "url", "id", "canonical"):
                        self.assertIn(field, rule)
                    re.compile(rule["host"])
                    re.compile(rule["url"])
                    self.assertIn(rule.get("method", "direct"), ("direct",))
                for method in site.get("download", {}).get("methods", []):
                    self.assertIn(method, ("gallery", "video", "direct"))
                capture = site.get("capture", {})
                for link in capture.get("links", []):
                    self.assertTrue(isinstance(link, str) or "sel" in link)

    def test_every_site_has_a_test_case(self):
        covered = {save.parse(c["url"])["site"]["name"] for c in CASES if c["key"]}
        self.assertEqual(covered, {s["name"] for s in save.SITES})

    def test_failure_reasons(self):
        cases = {
            "ERROR: This format is DRM protected": "drm",
            "ERROR: ffmpeg not found. Please install": "ffmpeg",
            "Sign in to confirm you're not a bot": "login",
            "Private video": "private",
            "HTTP Error 404: Not Found": "missing",
            "HTTP Error 429: Too Many Requests": "ratelimit",
            "Temporary failure in name resolution": "network",
            "something else": "failed",
        }
        for text, reason in cases.items():
            with self.subTest(text=text):
                self.assertEqual(save.explain([text], [])[0], reason)
        self.assertEqual(save.explain([], ["yt-dlp"])[0], "tool")


if __name__ == "__main__":
    unittest.main()


class Cookies(unittest.TestCase):
    """The browser login is only used when the user picked a browser in Settings."""

    def commands(self, config):
        import tempfile
        post = save.parse("https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        post["methods"] = ["gallery", "video"]
        with tempfile.TemporaryDirectory() as tmp:
            old_gallery, old_tool = save.gallery_command, save.tool
            save.gallery_command = lambda: ["gallery-dl"]
            save.tool = lambda name: name
            try:
                commands, _ = save.build_commands(post, tmp, config)
            finally:
                save.gallery_command, save.tool = old_gallery, old_tool
        return [cmd for cmd, _ in commands]

    def test_off_by_default(self):
        for config in ({}, {"cookiesFrom": ""}, {"cookiesFrom": None}, {"cookiesFrom": "netscape; rm -rf"}):
            for cmd in self.commands(config):
                self.assertNotIn("--cookies-from-browser", cmd)

    def test_on_when_chosen(self):
        for cmd in self.commands({"cookiesFrom": "Chrome"}):
            i = cmd.index("--cookies-from-browser")
            self.assertEqual(cmd[i + 1], "chrome")
            # The link is still the last argument.
            self.assertTrue(cmd[-1].startswith("https://"))


class Extension(unittest.TestCase):
    """scripts/build-extension.py turns capture.js and sites/ into a loadable extension."""

    def test_build(self):
        import subprocess, sys, tempfile
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "extension"
            subprocess.run([sys.executable, "-I", str(ROOT / "scripts/build-extension.py"), str(out)],
                           check=True, capture_output=True)
            manifest = json.loads((out / "manifest.json").read_text())
            self.assertEqual(manifest["manifest_version"], 3)
            self.assertIn("nativeMessaging", manifest["permissions"])
            core = (out / "generated/core.js").read_text()
            self.assertIn("function grabbitPick(SITES)", core)
            self.assertIn("function resolve(", core)
            sites = (out / "generated/sites.js").read_text()
            names = {json.loads(p.read_text())["name"] for p in (ROOT / "sites").glob("*.json")}
            for name in names:
                self.assertIn(f'"name": "{name}"', sites)

    def test_firefox_build(self):
        import subprocess, sys, tempfile, zipfile
        with tempfile.TemporaryDirectory() as tmp:
            out, xpi = Path(tmp) / "extension-firefox", Path(tmp) / "grabbit.xpi"
            subprocess.run([sys.executable, "-I", str(ROOT / "scripts/build-extension.py"), "--firefox",
                            "--xpi", str(xpi), str(out)], check=True, capture_output=True)
            manifest = json.loads((out / "manifest.json").read_text())
            chrome = json.loads((ROOT / "extension/manifest.json").read_text())
            self.assertEqual(manifest["manifest_version"], 3)
            self.assertEqual(manifest["version"], chrome["version"])
            self.assertEqual(manifest["permissions"], chrome["permissions"])
            self.assertEqual(manifest["host_permissions"], ["<all_urls>"])
            self.assertNotIn("key", manifest)
            self.assertNotIn("minimum_chrome_version", manifest)
            self.assertEqual(manifest["background"],
                             {"scripts": ["generated/core.js", "generated/sites.js", "background.js"]})
            for script in manifest["background"]["scripts"]:
                self.assertTrue((out / script).is_file(), script)
            gecko = manifest["browser_specific_settings"]["gecko"]
            self.assertEqual(gecko["id"], "grabbit@wiltrus.no")
            self.assertEqual(gecko["strict_min_version"], "128.0")
            self.assertEqual(gecko["data_collection_permissions"], {"required": ["none"]})
            # The app allows exactly this id in Firefox's host manifest.
            swift = (ROOT / "Sources/BrowserBridge.swift").read_text()
            self.assertIn(f'firefoxExtensionID = "{gecko["id"]}"', swift)
            with zipfile.ZipFile(xpi) as archive:
                names = set(archive.namelist())
                self.assertIn("manifest.json", names)
                self.assertIn("generated/core.js", names)
                self.assertEqual(json.loads(archive.read("manifest.json")), manifest)
            # The Chrome build is unchanged by the Firefox one.
            chrome_out = Path(tmp) / "extension"
            subprocess.run([sys.executable, "-I", str(ROOT / "scripts/build-extension.py"), str(chrome_out)],
                           check=True, capture_output=True)
            built = json.loads((chrome_out / "manifest.json").read_text())
            self.assertEqual(built["background"], {"service_worker": "background.js"})
            self.assertIn("key", built)
            self.assertNotIn("browser_specific_settings", built)

    def test_extension_id_matches_key(self):
        import base64, hashlib
        key = json.loads((ROOT / "extension/manifest.json").read_text())["key"]
        digest = hashlib.sha256(base64.b64decode(key)).hexdigest()[:32]
        extension_id = digest.translate(str.maketrans("0123456789abcdef", "abcdefghijklmnop"))
        swift = (ROOT / "Sources/BrowserBridge.swift").read_text()
        self.assertIn(f'extensionID = "{extension_id}"', swift)


class Codec(unittest.TestCase):
    def test_codec_from_ffmpeg(self):
        text = ("Input #0, matroska,webm, from 'a.webm':\n"
                "  Stream #0:0(eng): Video: vp9 (Profile 0), yuv420p(tv), 1920x1080, SAR 1:1, 25 fps\n"
                "  Stream #0:1(eng): Audio: opus, 48000 Hz, stereo, fltp\n")
        self.assertEqual(save.codec_from_ffmpeg(text), "vp9")
        self.assertEqual(save.codec_from_ffmpeg("  Stream #0:0[0x1](und): Video: h264 (High)"), "h264")
        self.assertEqual(save.codec_from_ffmpeg("  Stream #0:0: Audio: aac"), "")


class Generic(unittest.TestCase):
    """Links no site file knows: picture and video files, and pages for yt-dlp to try."""
    IMAGE = "https://cdn.example.net/photos/a.jpg"
    PAGE = "https://www.example.com/story?id=1"
    FROM = IMAGE + "#grabbit-from=https%3A%2F%2Fwww.example.com%2Fstory%3Fid%3D1"

    def test_split_page(self):
        self.assertEqual(save.split_page(self.FROM), (self.IMAGE, self.PAGE))
        self.assertEqual(save.split_page(self.IMAGE), (self.IMAGE, None))
        self.assertEqual(save.split_page(self.IMAGE + "#grabbit-from=javascript%3Aalert(1)"), (self.IMAGE, None))

    def test_parse_still_knows_only_site_files(self):
        self.assertIsNone(save.parse(self.FROM))
        # Known sites win, also with the page added.
        self.assertEqual(save.parse("https://i.redd.it/abc_123.jpg#grabbit-from=https%3A%2F%2Fx.com%2F")["key"],
                         "RedditImg_abc_123")

    def test_key_and_name(self):
        post = save.generic(self.FROM)
        key = "Web_" + __import__("hashlib").sha256(self.IMAGE.encode()).hexdigest()[:16]
        self.assertEqual(post["key"], key)
        self.assertEqual(save.generic(self.IMAGE)["key"], key)  # Same file, same key.
        self.assertEqual(post["site"]["name"], "example.com")  # The page, not the picture server.
        self.assertEqual(save.generic(self.IMAGE)["site"]["name"], "cdn.example.net")
        self.assertEqual(post["source"], self.PAGE)  # Where the file came from.
        self.assertEqual(save.generic(self.IMAGE)["source"], self.IMAGE)
        self.assertEqual(post["media"], self.IMAGE)
        self.assertEqual(post["referer"], self.PAGE)

    def test_methods(self):
        self.assertEqual(save.generic(self.FROM)["methods"], ["file"])
        self.assertEqual(save.generic("https://example.com/Clip.MP4")["methods"], ["file", "video"])
        self.assertEqual(save.generic(self.PAGE)["methods"], ["video"])
        self.assertEqual(save.generic("https://example.com/img?id=3", "image/jpeg")["methods"], ["file"])
        self.assertEqual(save.generic("https://example.com/v?id=3", "video/mp4")["methods"], ["file", "video"])
        self.assertEqual(save.generic(self.PAGE, "text/html")["methods"], ["video"])
        self.assertIsNone(save.generic("http://example.com/a.jpg"))
        self.assertIsNone(save.generic("ftp://example.com/a.jpg"))

    def test_generic_post_asks_the_server(self):
        old = save.content_type
        asked = []
        save.content_type = lambda url, referer=None: asked.append((url, referer)) or "image/png"
        try:
            self.assertEqual(save.generic_post("https://example.com/img?id=3")["methods"], ["file"])
            self.assertEqual(save.generic_post(self.FROM)["methods"], ["file"])
        finally:
            save.content_type = old
        self.assertEqual(asked, [("https://example.com/img?id=3", None)])  # Not for a .jpg.

    def test_content_type(self):
        from unittest import mock
        answers = iter(["405 text/html", "206 image/webp; charset=binary"])
        run = lambda cmd, **kw: mock.Mock(stdout=next(answers))
        with mock.patch.object(save.subprocess, "run", run):
            self.assertEqual(save.content_type(self.IMAGE), "image/webp")
        with mock.patch.object(save.subprocess, "run", lambda cmd, **kw: mock.Mock(stdout="404 text/html")):
            self.assertEqual(save.content_type(self.IMAGE), "")

    def commands(self, url, config=None):
        import tempfile
        old = save.ytdlp_command
        save.ytdlp_command = lambda: ["yt-dlp"]
        try:
            with tempfile.TemporaryDirectory() as tmp:
                post = save.generic(url)
                post["methods"] = ["file", "video"]
                commands, missing = save.build_commands(post, tmp, config or {})
        finally:
            save.ytdlp_command = old
        self.assertEqual(missing, [])
        return {sub: cmd for cmd, sub in commands}

    def test_commands_with_page(self):
        commands = self.commands(self.FROM)
        curl = commands["f"]
        self.assertEqual(curl[0], "/usr/bin/curl")
        self.assertIn("-fsSL", curl)
        self.assertEqual(curl[curl.index("--max-filesize") + 1], "2G")
        self.assertEqual(curl[curl.index("-e") + 1], self.PAGE)
        self.assertIn("Safari", curl[curl.index("-A") + 1])
        self.assertEqual(curl[-1], self.IMAGE)  # Without the fragment.
        ytdlp = commands["v"]
        self.assertEqual(ytdlp[ytdlp.index("--referer") + 1], self.PAGE)
        self.assertIn("--playlist-items", ytdlp)
        self.assertEqual(ytdlp[-1], self.IMAGE)

    def test_commands_without_page(self):
        commands = self.commands(self.PAGE, {"quality": "best"})
        self.assertNotIn("-e", commands["f"])
        self.assertNotIn("--referer", commands["v"])
        self.assertNotIn("-S", commands["v"])
        self.assertEqual(commands["v"][-1], self.PAGE)
        self.assertIn("-S", self.commands(self.PAGE, {"quality": "compatible"})["v"])

    def test_name_by_type(self):
        import tempfile
        png = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x06\x00\x00\x00\x1f\x15\xc4\x89"
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder / "download").write_bytes(png)
            save.name_by_type(folder)
            self.assertEqual([p.name for p in folder.iterdir()], ["download.png"])
            (folder / "download.png").unlink()
            (folder / "download").write_text("<!doctype html><html><body>Forbidden</body></html>")
            save.name_by_type(folder)
            self.assertEqual(list(folder.iterdir()), [])

    def test_failure_reasons(self):
        self.assertEqual(save.explain(["curl: (63) Maximum file size exceeded"], [])[0], "toolarge")
        self.assertEqual(save.explain(["ERROR: Unsupported URL: https://example.com/"], [])[0], "unsupported")

    def test_copied_media_link_is_accepted(self):
        import tempfile
        old_download, old_root = save.download, save.ROOT
        save.download = lambda post: save.result(True, post["key"])
        try:
            with tempfile.TemporaryDirectory() as tmp:
                save.ROOT = Path(tmp)
                answer = save.main("url", ("Look: " + self.IMAGE + ".").encode())
        finally:
            save.download, save.ROOT = old_download, old_root
        self.assertTrue(answer["ok"])
        self.assertTrue(answer["message"].startswith("Web_"))
