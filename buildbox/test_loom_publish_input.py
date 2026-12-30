import contextlib
import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest

HERE = Path(__file__).parent
spec = importlib.util.spec_from_file_location("loom_publish_input", HERE / "loom-publish.py")
publish = importlib.util.module_from_spec(spec)
spec.loader.exec_module(publish)


class BadInputTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.root = Path(self.directory.name)

    def tearDown(self):
        self.directory.cleanup()

    def run_tool(self, *arguments):
        errors = io.StringIO()
        with contextlib.redirect_stderr(errors):
            status = publish.main(["--repository", str(self.root)] + [str(argument) for argument in arguments])
        return status, errors.getvalue()

    def refused(self, *arguments):
        status, errors = self.run_tool(*arguments)
        self.assertEqual(status, 2, errors)
        self.assertTrue(errors.startswith("loom-publish: "), errors)
        self.assertEqual(len(errors.strip().splitlines()), 1, errors)

    def test_sign_skins_names_a_missing_folder(self):
        self.refused("sign-skins", self.root / "absent")

    def test_pack_names_a_missing_manifest(self):
        self.refused("pack", "--manifest", self.root / "absent.json", "--output", self.root / "out.zip")

    def test_pack_refuses_a_manifest_that_is_not_json_or_not_utf8(self):
        manifest = self.root / "manifest.json"
        for content in (b"{bad", b"\xff\xfe\x00"):
            manifest.write_bytes(content)
            self.refused("pack", "--manifest", manifest, "--output", self.root / "out.zip")

    def test_pack_refuses_a_manifest_of_the_wrong_shape(self):
        manifest = self.root / "manifest.json"
        for content in ([], {}, {"files": {}}, {"files": [1]}, {"files": [{"id": "a"}]}):
            manifest.write_text(json.dumps(content))
            self.refused("pack", "--manifest", manifest, "--output", self.root / "out.zip")

    def test_pack_names_a_listed_screen_that_was_not_given(self):
        manifest = self.root / "manifest.json"
        manifest.write_text(json.dumps({"files": [{"id": "a.b", "sha256": "0", "size": 1}]}))
        self.refused("pack", "--manifest", manifest, "--output", self.root / "out.zip")

    def test_baseline_refuses_a_snapshot_that_is_not_json_or_not_utf8(self):
        snapshot = self.root / "app-snapshot.json"
        for content in (b"{bad", b"\xff\xfe\x00"):
            snapshot.write_bytes(content)
            self.refused("baseline", "--snapshot", snapshot)

    def test_baseline_refuses_a_snapshot_of_the_wrong_shape(self):
        snapshot = self.root / "app-snapshot.json"
        for content in ([1], {"flavour": "beta"}):
            snapshot.write_text(json.dumps(content))
            self.refused("baseline", "--snapshot", snapshot)


if __name__ == "__main__":
    unittest.main()
