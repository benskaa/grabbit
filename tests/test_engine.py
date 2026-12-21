"""File names, duplicates, progress and the result fields the app keeps in its history.
Run with: python3 -m unittest discover -s tests"""
import importlib.util
import json
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("save_engine", ROOT / "save.py")
save = importlib.util.module_from_spec(spec)
spec.loader.exec_module(save)


class Naming(unittest.TestCase):
    def test_default_name_is_unchanged(self):
        self.assertEqual(save.file_stem("Instagram_C0ffee", 1, None, "date", "2026-12-21"),
                         "2026-12-21_Instagram_C0ffee_01")
        # An account is only used when the naming asks for it.
        self.assertEqual(save.file_stem("Instagram_C0ffee", 2, "natgeo", "date", "2026-12-21"),
                         "2026-12-21_Instagram_C0ffee_02")

    def test_account_namings(self):
        self.assertEqual(save.file_stem("Instagram_C0ffee", 1, "natgeo", "date-account", "2026-12-21"),
                         "2026-12-21_@natgeo_Instagram_C0ffee_01")
        self.assertEqual(save.file_stem("YouTube_abc", 3, "@RickAstleyYT", "account-date", "2026-12-21"),
                         "@RickAstleyYT_2026-12-21_YouTube_abc_03")
        # Without a known account, the default name.
        self.assertEqual(save.file_stem("Web_1234", 1, None, "date-account", "2026-12-21"),
                         "2026-12-21_Web_1234_01")
        # An unknown naming falls back to the default.
        self.assertEqual(save.file_stem("Web_1234", 1, "x", "nonsense", "2026-12-21"), "2026-12-21_Web_1234_01")

    def test_account_tag_is_a_plain_file_name(self):
        self.assertEqual(save.account_tag("@natgeo"), "natgeo")
        self.assertEqual(save.account_tag("u/spez"), "spez")
        self.assertEqual(save.account_tag("Rick Astley"), "Rick_Astley")
        self.assertEqual(save.account_tag("Bjørn Ærøskøbing"), "Bjorn_AEroskobing")
        self.assertEqual(save.account_tag("Café/../*?"), "Cafe")
        self.assertEqual(save.account_tag("..."), None)
        self.assertEqual(save.account_tag(""), None)
        self.assertEqual(save.account_tag(None), None)
        self.assertLessEqual(len(save.account_tag("a" * 200)), 40)

    def test_duplicates_are_found_under_every_naming(self):
        key = "Instagram_C0ffee"
        for naming in save.NAMINGS:
            for account in (None, "natgeo", "nat_geo_travel", "Rick Astley"):
                with self.subTest(naming=naming, account=account), tempfile.TemporaryDirectory() as tmp:
                    folder = Path(tmp)
                    name = save.file_stem(key, 1, account, naming, "2026-01-02") + ".jpg"
                    (folder / name).write_bytes(b"x")
                    self.assertEqual([p.name for p in save.already_saved(folder, key)], [name])

    def test_duplicates_ignore_other_posts_and_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            for name in ("2026-01-02_Instagram_C0ffee2_01.jpg",    # another post
                         "2026-01-02_Foo_Instagram_C0ffee_01.jpg",  # another key that ends the same
                         "2026-01-02_Instagram_C0ffee_01.json",     # not a picture or video
                         "Instagram_C0ffee_01.jpg",                 # no date
                         "notes_Instagram_C0ffee_01.jpg"):
                (folder / name).write_bytes(b"x")
            (folder / "2026-01-02_Instagram_C0ffee_02.jpg").write_bytes(b"")  # empty
            self.assertEqual(save.already_saved(folder, "Instagram_C0ffee"), [])
            (folder / "2026-01-02_Instagram_C0ffee_01.jpg").write_bytes(b"x")
            (folder / "@natgeo_2026-01-03_Instagram_C0ffee_02.mp4").write_bytes(b"x")
            self.assertEqual([p.name for p in save.already_saved(folder, "Instagram_C0ffee")],
                             ["2026-01-02_Instagram_C0ffee_01.jpg", "@natgeo_2026-01-03_Instagram_C0ffee_02.mp4"])


class Accounts(unittest.TestCase):
    def test_account_in_metadata(self):
        # yt-dlp: YouTube handle, Instagram's username is in "channel" (uploader_id is a number).
        self.assertEqual(save.account_in({"uploader_id": "@RickAstleyYT", "uploader": "Rick Astley"}), "@RickAstleyYT")
        self.assertEqual(save.account_in({"uploader_id": "1234567", "channel": "natgeo", "uploader": "Nat Geo"}), "natgeo")
        self.assertEqual(save.account_in({"uploader_id": "UCuAXFkgsw1L7xaCfnd5JJOw", "uploader": "Rick Astley"}),
                         "Rick Astley")
        self.assertEqual(save.account_in({"uploader_id": None, "channel": None, "uploader": "spez"}), "spez")
        # gallery-dl: Instagram, X, Pinterest, Behance, Reddit.
        self.assertEqual(save.account_in({"username": "natgeo", "owner_id": "123"}), "natgeo")
        self.assertEqual(save.account_in({"author": {"name": "jack", "nick": "Jack"}}), "jack")
        self.assertEqual(save.account_in({"pinner": {"username": "pinfan", "full_name": "Pin Fan"}}), "pinfan")
        self.assertEqual(save.account_in({"owners": [{"username": "studio", "display_name": "Studio"}]}), "studio")
        self.assertEqual(save.account_in({"author": "[deleted]"}), None)
        self.assertEqual(save.account_in({}), None)
        self.assertEqual(save.account_in(["not", "a", "dict"]), None)

    def test_account_from_downloader_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertIsNone(save.account_from(tmp))
            (Path(tmp) / "g").mkdir()
            (Path(tmp) / "g" / "1.jpg.json").write_text(json.dumps({"username": "fromgallery"}))
            self.assertEqual(save.account_from(tmp), "fromgallery")
            # yt-dlp's file wins, and a broken line doesn't stop it.
            (Path(tmp) / save.ACCOUNT_FILE).write_text('not json\n{"uploader_id": "@handle"}\n')
            self.assertEqual(save.account_from(tmp), "@handle")

    def test_downloaders_are_asked(self):
        ytdlp = ["yt-dlp", "--ignore-config", "-o", "v/%(autonumber)s.%(ext)s", "https://youtu.be/x"]
        cmd = save.with_extras(ytdlp, "v")
        self.assertEqual(cmd[-1], "https://youtu.be/x")
        self.assertIn("--progress-template", cmd)
        self.assertIn("--newline", cmd)
        self.assertIn("--print-to-file", cmd)
        self.assertEqual(save.with_extras(["gallery-dl", "-D", "g", "https://x"], "g"),
                         ["gallery-dl", "-D", "g", "--write-metadata", "https://x"])
        curl = ["/usr/bin/curl", "-o", "f/download", "https://x/a.jpg"]
        self.assertEqual(save.with_extras(curl, "f"), curl)
        self.assertEqual(ytdlp[-1], "https://youtu.be/x")  # The original is left alone.


class Progress(unittest.TestCase):
    def test_progress_values(self):
        self.assertEqual(save.progress_values("GRABBIT-PROGRESS 42.1\n[download] x\nGRABBIT-PROGRESS 100.0"),
                         [42.1, 100.0])
        self.assertEqual(save.progress_values("GRABBIT-PROGRESS NA\nGRABBIT-PROGRESS 7"), [7.0])
        self.assertEqual(save.progress_values("GRABBIT-PROGRESS 140"), [100.0])
        self.assertEqual(save.progress_values("nothing here"), [])

    def test_run_download_passes_progress_on(self):
        script = ("mkdir -p v; for p in 0.0 12.5 12.9 50.0 NA 100.0; do "
                  "echo \"GRABBIT-PROGRESS $p\"; echo data >> v/file; sleep 0.05; done; "
                  "echo 'ERROR: something' >&2")
        told = []
        with tempfile.TemporaryDirectory() as tmp, \
                mock.patch.object(save, "tell", lambda kind, value="": told.append((kind, value))):
            code, _, err = save.run_download(["/bin/sh", "-c", script], tmp, time.monotonic() + 10)
        self.assertEqual(code, 0)
        # One line per whole percent, and the error output stays apart from it.
        self.assertEqual(told, [("GRABBIT-PROGRESS", "0.0"), ("GRABBIT-PROGRESS", "12.5"),
                                ("GRABBIT-PROGRESS", "50.0"), ("GRABBIT-PROGRESS", "100.0")])
        self.assertIn("ERROR: something", err)
        self.assertNotIn("GRABBIT-PROGRESS", err)

    def test_quiet_downloader_still_times_out(self):
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(save, "IDLE_SECONDS", 0.5), \
                mock.patch.object(save, "tell", lambda *a: None):
            with self.assertRaises(save.subprocess.TimeoutExpired):
                # Progress lines alone are not progress: no file grows.
                save.run_download(["/bin/sh", "-c", "while :; do echo 'GRABBIT-PROGRESS 1'; sleep 0.1; done"],
                                  tmp, time.monotonic() + 0.5)

    def test_engine_prints_progress_on_stderr_only(self):
        import subprocess
        code = ("import importlib.util, sys\n"
                f"spec = importlib.util.spec_from_file_location('s', {str(ROOT / 'save.py')!r})\n"
                "s = importlib.util.module_from_spec(spec); spec.loader.exec_module(s)\n"
                "s.tell(s.PROGRESS, '42.0'); print('{}')\n")
        run = subprocess.run([sys.executable, "-I", "-c", code], capture_output=True, text=True, timeout=30)
        self.assertEqual(run.stdout, "{}\n")
        self.assertEqual(run.stderr, "GRABBIT-PROGRESS 42.0\n")


class Results(unittest.TestCase):
    def test_result_has_history_fields(self):
        answer = save.result(True, "Saved", ["/a.jpg"], page="https://example.com/p", site="example.com",
                             account="someone")
        self.assertEqual(answer, {"ok": True, "message": "Saved", "files": ["/a.jpg"], "reason": None,
                                  "page": "https://example.com/p", "site": "example.com", "account": "someone"})
        # Older fields keep their meaning, and the new ones are always there.
        self.assertEqual(set(save.result(False, "No")), {"ok", "message", "files", "reason", "page", "site", "account"})

    def download(self, folder, naming, account):
        post = save.generic("https://example.com/a.jpg#grabbit-from=https%3A%2F%2Fexample.com%2Fpage")

        def commands(post, tmp, config):
            meta = f"echo '{json.dumps({'uploader_id': account})}' > {save.ACCOUNT_FILE}; " if account else ""
            return [(["/bin/sh", "-c", meta + "mkdir -p v; printf 'x' > v/00001.mp4"], "v")], []

        with mock.patch.object(save, "ROOT", folder), mock.patch.object(save, "build_commands", commands), \
                mock.patch.object(save, "load_config", lambda: {"naming": naming}), \
                mock.patch.object(save, "needs_conversion", lambda p: False), \
                mock.patch.object(save, "publish", lambda p, dest, url=None: save.os.link(p, dest)), \
                mock.patch.object(save, "with_extras", lambda cmd, sub: cmd), \
                mock.patch.object(save, "day", lambda: "2026-12-21"):
            return save.download(post), post

    def test_download_reports_page_site_and_account(self):
        with tempfile.TemporaryDirectory() as tmp:
            answer, post = self.download(Path(tmp), "date-account", "@someone")
            self.assertTrue(answer["ok"], answer)
            self.assertEqual(answer["page"], "https://example.com/page")
            self.assertEqual(answer["site"], "example.com")
            self.assertEqual(answer["account"], "@someone")
            self.assertEqual([Path(f).name for f in answer["files"]],
                             [f"2026-12-21_@someone_{post['key']}_01.mp4"])
            # The same post again is found, though the naming has changed since.
            again, _ = self.download(Path(tmp), "date", None)
            self.assertTrue(again["message"].startswith("Already in"))
            self.assertEqual(again["files"], answer["files"])
            self.assertEqual(again["page"], "https://example.com/page")

    def test_download_without_account_uses_the_default_name(self):
        with tempfile.TemporaryDirectory() as tmp:
            answer, post = self.download(Path(tmp), "account-date", None)
            self.assertIsNone(answer["account"])
            self.assertEqual([Path(f).name for f in answer["files"]], [f"2026-12-21_{post['key']}_01.mp4"])


if __name__ == "__main__":
    unittest.main()
