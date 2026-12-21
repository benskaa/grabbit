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
