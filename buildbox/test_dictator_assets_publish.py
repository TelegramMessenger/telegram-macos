import shutil
import contextlib
import hashlib
import http.server
import importlib.util
import io
import json
import os
from pathlib import Path
import sys
import tempfile
import threading
import unittest
from unittest import mock

HERE = Path(__file__).parent
spec = importlib.util.spec_from_file_location("dictator_assets_publish", HERE / "dictator-assets-publish.py")
publisher = importlib.util.module_from_spec(spec)
spec.loader.exec_module(publisher)
loom_spec = importlib.util.spec_from_file_location("loom_publish_tests", HERE / "test_loom_publish.py")
loom_tests = importlib.util.module_from_spec(loom_spec)
loom_spec.loader.exec_module(loom_tests)

TOOLS = tempfile.mkdtemp(prefix="dictator-assets-tools-")


def digest(data):
    return hashlib.sha256(data).hexdigest()


class Fixture:
    def __init__(self, root):
        self.root = Path(root)
        self.key = self.root / "ed25519_private_seed.txt"
        self.public_key = publisher.LOOM["Signer"](str(publisher.REPOSITORY), str(self.key), "", TOOLS).run("generate", str(self.key))
        self.assets = self.root / "assets"
        self.records = self.root / "records"
        self.layers = {}
        for name, payload in (("golden-base", b"disk" * 1000), ("memory-pack", b"pack" * 700)):
            self.add(name, payload)
        self.catalog = self.root / "7" / "manifest.json"
        self.catalog.parent.mkdir()
        self.catalog.write_text(json.dumps({"build": "7", "layers": self.layers}))

    def add(self, name, payload):
        files = [{"path": "payload.bin", "bytes": len(payload), "sha256": digest(payload)}]
        stamp = publisher.fingerprint(files)
        folder = self.assets / name / stamp
        folder.mkdir(parents=True)
        archive = folder / ("dictator-%s-%s.tar" % (name, stamp))
        archive.write_bytes(payload + b"tar")
        layer = {"name": name, "fingerprint": stamp, "files": files, "archive": {"name": archive.name, "bytes": archive.stat().st_size, "sha256": digest(archive.read_bytes())}}
        (folder / ("dictator-%s-%s.json" % (name, stamp))).write_text(json.dumps(layer))
        self.layers[name] = layer
        return archive

    def arguments(self, *extra):
        return ["dictator-assets-publish.py", "--build", "7", "--catalog", str(self.catalog), "--assets", str(self.assets), "--channel-id", "-1001234", "--channel-name", "@qwekfojklhr", "--records", str(self.records), "--key", str(self.key)] + list(extra)


class FakeBotAPIWithCopy(loom_tests.FakeBotAPI):
    def do_POST(self):
        if self.path.rsplit("/", 1)[-1] != "copyMessage":
            return super().do_POST()
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        fields = loom_tests.parse_multipart(self.headers.get("Content-Type", ""), body)
        self.server.calls.append(("copyMessage", fields))
        if self.server.refuse_copy:
            self.reply(400, {"ok": False, "error_code": 400, "description": "Bad Request: message to copy not found"})
            return
        self.server.message_id += 1
        self.reply(200, {"ok": True, "result": {"message_id": self.server.message_id}})


@unittest.skipUnless(shutil.which("xcrun"), "the publisher signs with a helper built by xcrun swiftc (CryptoKit): needs a Mac")
class DictatorAssetsPublishTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.fixture = Fixture(self.directory.name)
        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), FakeBotAPIWithCopy)
        self.server.refuse_copy = False
        self.server.calls = []
        self.server.message_id = 100
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.environment = mock.patch.dict(os.environ, {"LOOM_PUBLIC_KEY": self.fixture.public_key, "LOOM_SIGN_CACHE": TOOLS, "TELEHARNESS_BOT_API": "http://127.0.0.1:%d" % self.server.server_port, "bot_id": "1", "bot_token": "token"})
        self.environment.start()

    def tearDown(self):
        self.environment.stop()
        self.server.shutdown()
        self.server.server_close()
        self.directory.cleanup()

    def publish(self, *extra):
        output = io.StringIO()
        with mock.patch.object(sys, "argv", self.fixture.arguments(*extra)), contextlib.redirect_stdout(output), contextlib.redirect_stderr(output):
            status = publisher.main()
        return status, output.getvalue()

    def sent(self):
        return [call[1] for call in self.server.calls if call[0] == "sendDocument"]

    def test_each_pair_is_posted_archive_first_with_a_signed_manifest_and_never_again(self):
        status, output = self.publish()
        self.assertEqual(status, 0, output)
        sent = self.sent()
        names = [item["document"]["filename"] for item in sent]
        base = self.fixture.layers["golden-base"]["fingerprint"]
        pack = self.fixture.layers["memory-pack"]["fingerprint"]
        self.assertEqual(names, ["dictator-golden-base-%s.tar" % base, "dictator-golden-base-%s.json" % base, "dictator-memory-pack-%s.tar" % pack, "dictator-memory-pack-%s.json" % pack])
        self.assertTrue(all(item["chat_id"] == "-1001234" for item in sent))
        signed = sent[1]["document"]["data"]
        content, signature = loom_tests.publish.document_content(signed.replace(publisher.SIGNATURE_PREFIX, loom_tests.publish.SIGNATURE_PREFIX))
        manifest = json.loads(content)
        self.assertEqual(manifest["dictatorBuild"], 7)
        self.assertEqual(manifest["archive"], self.fixture.layers["golden-base"]["archive"])
        publisher.LOOM["Signer"](str(publisher.REPOSITORY), str(self.fixture.key), self.fixture.public_key, TOOLS).verify(content, signature)
        self.assertTrue(signed.endswith(b"\n-->\n") and signed.count(publisher.SIGNATURE_PREFIX) == 1)
        status, output = self.publish()
        self.assertEqual(status, 0, output)
        self.assertEqual(len(self.sent()), 4, "an unchanged layer is never posted again")
        self.assertIn("Already in the channel", output)

    def copied(self):
        return [call[1] for call in self.server.calls if call[0] == "copyMessage"]

    def test_an_archive_posted_to_another_channel_is_copied_and_only_the_manifest_is_uploaded(self):
        status, output = self.publish()
        self.assertEqual(status, 0, output)
        first = {item["document"]["filename"]: index for index, item in enumerate(self.sent())}
        self.server.calls.clear()
        status, output = self.publish("--channel-id", "-1005678", "--channel-name", "")
        self.assertEqual(status, 0, output)
        copied = self.copied()
        self.assertEqual([(item["chat_id"], item["from_chat_id"]) for item in copied], [("-1005678", "-1001234")] * 2)
        self.assertEqual(sorted(int(item["message_id"]) for item in copied), [101, 103])
        names = [item["document"]["filename"] for item in self.sent()]
        self.assertTrue(names and all(name.endswith(".json") for name in names), names)
        self.assertEqual(len(first), 4)
        record = json.loads((self.fixture.records / "-1005678" / ("golden-base-%s.json" % self.fixture.layers["golden-base"]["fingerprint"])).read_text())
        self.assertEqual(record["sha256"], self.fixture.layers["golden-base"]["archive"]["sha256"])

    def test_an_archive_is_uploaded_when_the_other_post_has_no_matching_checksum_or_the_copy_fails(self):
        status, output = self.publish()
        self.assertEqual(status, 0, output)
        base = self.fixture.layers["golden-base"]["fingerprint"]
        record = self.fixture.records / "-1001234" / ("golden-base-%s.json" % base)
        entry = json.loads(record.read_text())
        entry.pop("sha256")
        record.write_text(json.dumps(entry))
        self.server.refuse_copy = True
        self.server.calls.clear()
        status, output = self.publish("--channel-id", "-1005678", "--channel-name", "")
        self.assertEqual(status, 0, output)
        names = [item["document"]["filename"] for item in self.sent()]
        self.assertIn("dictator-golden-base-%s.tar" % base, names)
        self.assertIn("dictator-memory-pack-%s.tar" % self.fixture.layers["memory-pack"]["fingerprint"], names)
        self.assertEqual(len(self.copied()), 1)
        self.assertIn("couldn't copy", output)

    def test_an_archive_that_does_not_match_its_manifest_is_never_posted(self):
        base = self.fixture.layers["golden-base"]
        archive = self.fixture.assets / "golden-base" / base["fingerprint"] / base["archive"]["name"]
        data = bytearray(archive.read_bytes())
        data[0] ^= 1
        archive.write_bytes(bytes(data))
        status, output = self.publish()
        self.assertEqual(status, 1)
        self.assertIn("doesn't match its manifest", output)
        self.assertEqual(self.sent(), [])

    def test_a_catalog_for_another_build_or_a_foreign_key_is_refused(self):
        catalog = json.loads(self.fixture.catalog.read_text())
        catalog["build"] = "8"
        self.fixture.catalog.write_text(json.dumps(catalog))
        status, output = self.publish()
        self.assertEqual(status, 1)
        self.assertIn("not 7", output)
        catalog["build"] = "7"
        self.fixture.catalog.write_text(json.dumps(catalog))
        other = Path(self.directory.name) / "other.txt"
        publisher.LOOM["Signer"](str(publisher.REPOSITORY), str(other), "", TOOLS).run("generate", str(other))
        status, output = self.publish("--key", str(other))
        self.assertEqual(status, 1)
        self.assertIn("is not the app's update key", output)
        self.assertEqual(self.sent(), [])

    def test_a_dry_run_signs_and_writes_the_manifests_and_posts_nothing(self):
        out = Path(self.directory.name) / "signed"
        status, output = self.publish("--dry-run", "--out", str(out))
        self.assertEqual(status, 0, output)
        self.assertEqual(self.sent(), [])
        self.assertEqual(len(list(out.iterdir())), 2)


if __name__ == "__main__":
    unittest.main()
