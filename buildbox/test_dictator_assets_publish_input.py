import contextlib
import importlib.util
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

HERE = Path(__file__).parent
spec = importlib.util.spec_from_file_location("dictator_assets_publish_input", HERE / "dictator-assets-publish.py")
publisher = importlib.util.module_from_spec(spec)
spec.loader.exec_module(publisher)


class BadInputTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.root = Path(self.directory.name)

    def tearDown(self):
        self.directory.cleanup()

    def run_tool(self, *arguments):
        errors = io.StringIO()
        with mock.patch.object(sys, "argv", ["dictator-assets-publish.py", "--build", "7", "--dry-run", *map(str, arguments)]), contextlib.redirect_stderr(errors), contextlib.redirect_stdout(io.StringIO()):
            status = publisher.main()
        return status, errors.getvalue()

    def refused(self, *arguments):
        status, errors = self.run_tool(*arguments)
        self.assertEqual(status, 2, errors)
        self.assertTrue(errors.startswith("dictator-assets-publish.py: "), errors)
        self.assertEqual(len(errors.strip().splitlines()), 1, errors)

    def catalog(self, content):
        path = self.root / "manifest.json"
        if isinstance(content, bytes):
            path.write_bytes(content)
        else:
            path.write_text(json.dumps(content))
        return ["--catalog", path, "--assets", self.root]

    def test_a_catalog_that_is_missing_or_not_json_or_not_utf8_is_refused(self):
        self.refused("--catalog", self.root / "absent.json", "--assets", self.root)
        self.refused(*self.catalog(b"{bad"))
        self.refused(*self.catalog(b"\xff\xfe\x00"))

    def test_a_catalog_of_the_wrong_shape_is_refused(self):
        for content in ([], {"build": "7", "layers": []}, {"build": "7", "layers": {"golden-base": "x"}}):
            self.refused(*self.catalog(content))

    def test_a_pair_whose_manifest_is_unreadable_or_of_the_wrong_shape_is_refused(self):
        sidecar = self.root / "dictator-golden-base-0123456789abcdef.json"
        self.refused("--pair", sidecar)
        for content in (b"{bad", b"\xff\xfe\x00", b"[1]", b'{"files": [1]}', b'{"files": [], "archive": 3}'):
            sidecar.write_bytes(content)
            self.refused("--pair", sidecar)

    def test_archive_fields_are_validated_before_reading_the_archive(self):
        name = "golden-base"
        files = [{"path": "example", "bytes": 1, "sha256": "a" * 64}]
        fingerprint = publisher.fingerprint(files)
        stem = f"dictator-{name}-{fingerprint}"
        sidecar = self.root / f"{stem}.json"
        archive = {"name": f"{stem}.tar", "bytes": 1, "sha256": "a" * 64}
        for change in ({"name": []}, {"bytes": "1"}, {"bytes": True}, {"bytes": -1}, {"sha256": "g" * 64}):
            with self.subTest(change=change):
                manifest = {"name": name, "fingerprint": fingerprint, "files": files, "archive": {**archive, **change}}
                sidecar.write_text(json.dumps(manifest))
                self.refused("--pair", sidecar)


if __name__ == "__main__":
    unittest.main()
