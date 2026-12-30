import contextlib
import importlib.util
import io
from pathlib import Path
import shutil
import tempfile
import unittest

HERE = Path(__file__).parent
spec = importlib.util.spec_from_file_location("loom_strip_sources", HERE / "loom-strip-sources.py")
strip = importlib.util.module_from_spec(spec)
spec.loader.exec_module(strip)


class StripTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.app = Path(self.directory.name) / "Telegram.app"
        self.files = {
            "Contents/Resources/ChatUI_ChatUI.bundle/Contents/Resources/Loom/chat.info.loom": b"source",
            "Contents/Resources/ChatUI_ChatUI.bundle/Contents/Resources/Loom/chat.info.loomb": b"binary",
            "Contents/Resources/ChatUI_ChatUI.bundle/Contents/Resources/Loom/chat.info.test.loom": b"test",
            "Contents/Resources/ChatUI_ChatUI.bundle/Contents/Resources/Loom/chat.info.mock.json": b"{}",
            "Contents/Resources/ChatUI_ChatUI.bundle/Contents/Resources/Loom/chat.drawn.part.loom": b"module",
            "Contents/Resources/Loom_LoomTelegram.bundle/Contents/Resources/prelude.loom": b"prelude",
            "Contents/Resources/Loom_LoomCompiler.bundle/Contents/Resources/Docs/modules/vec3.loom": b"module",
            "Contents/Resources/LoomTelegramAPI_LoomTelegramAPI.bundle/Contents/Resources/Pages/telegram.page.loom": b"page",
            "Contents/Resources/Loom/stray.loom": b"not a package bundle",
        }
        for path, data in self.files.items():
            target = self.app / path
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)

    def tearDown(self):
        self.directory.cleanup()

    def run_strip(self, *arguments):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            strip.main(list(arguments) + [str(self.app)])
        return output.getvalue()

    def remaining(self):
        return sorted(str(path.relative_to(self.app)) for path in self.app.rglob("*") if path.is_file())

    def test_release_bundles_drop_screen_sources_and_keep_compiled_screens(self):
        with self.assertRaises(SystemExit):
            self.run_strip("--check")
        output = self.run_strip()
        self.assertIn("removed 4 Loom source file(s)", output)
        self.assertEqual(self.remaining(), sorted([
            "Contents/Resources/ChatUI_ChatUI.bundle/Contents/Resources/Loom/chat.info.loomb",
            "Contents/Resources/Loom_LoomTelegram.bundle/Contents/Resources/prelude.loom",
            "Contents/Resources/Loom_LoomCompiler.bundle/Contents/Resources/Docs/modules/vec3.loom",
            "Contents/Resources/LoomTelegramAPI_LoomTelegramAPI.bundle/Contents/Resources/Pages/telegram.page.loom",
            "Contents/Resources/Loom/stray.loom",
        ]))
        self.assertIn("1 compiled screens and no Loom sources", self.run_strip("--check"))

    def test_the_bundles_of_other_systems_have_no_contents_folder(self):
        for file in (*self.app.glob("Contents/Resources/*.bundle/Contents/Resources/*"), *self.app.glob("Contents/Resources/Loom")):
            target = self.app / file.relative_to(self.app / "Contents/Resources").as_posix().replace("Contents/Resources/", "")
            target.parent.mkdir(exist_ok=True)
            file.rename(target)
        shutil.rmtree(self.app / "Contents")
        self.assertIn("removed 4 Loom source file(s)", self.run_strip())
        self.assertEqual(self.remaining(), sorted([
            "ChatUI_ChatUI.bundle/Loom/chat.info.loomb",
            "Loom_LoomTelegram.bundle/prelude.loom",
            "Loom_LoomCompiler.bundle/Docs/modules/vec3.loom",
            "LoomTelegramAPI_LoomTelegramAPI.bundle/Pages/telegram.page.loom",
            "Loom/stray.loom",
        ]))

    def test_android_resources_contain_compiled_screens(self):
        shutil.rmtree(self.app / "Contents")
        folder = self.app / "ChatUI_ChatUI.resources/Loom"
        folder.mkdir(parents=True)
        for suffix in ("loom", "loomb", "mock.json"):
            (folder / f"chat.info.{suffix}").write_bytes(b"screen")
        self.assertIn("removed 2 Loom source file(s)", self.run_strip())
        self.assertEqual(self.remaining(), ["ChatUI_ChatUI.resources/Loom/chat.info.loomb"])

    def test_an_app_without_compiled_screens_is_not_stripped(self):
        (self.app / "Contents/Resources/ChatUI_ChatUI.bundle/Contents/Resources/Loom/chat.info.loomb").unlink()
        with self.assertRaises(SystemExit):
            self.run_strip()
        self.assertIn("Contents/Resources/ChatUI_ChatUI.bundle/Contents/Resources/Loom/chat.info.loom", self.remaining())


if __name__ == "__main__":
    unittest.main()
