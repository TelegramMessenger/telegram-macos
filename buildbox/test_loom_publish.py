import base64
import contextlib
import http.server
import importlib.util
import io
import json
import os
from pathlib import Path
import plistlib
import runpy
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
import zipfile

HERE = Path(__file__).parent
spec = importlib.util.spec_from_file_location("loom_publish", HERE / "loom-publish.py")
publish = importlib.util.module_from_spec(spec)
spec.loader.exec_module(publish)

TOOLS = tempfile.mkdtemp(prefix="loom-publish-tools-")


def run(directory, *arguments):
    return subprocess.run(["git", "-C", str(directory)] + list(arguments), check=True, capture_output=True, text=True).stdout.strip()


class FakeBotAPI(http.server.BaseHTTPRequestHandler):
    def log_message(self, *arguments):
        pass

    def do_GET(self):
        self.reply(200, {"ok": True, "result": True})

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        method = self.path.rsplit("/", 1)[-1]
        server = self.server
        if method == "getChat":
            server.calls.append(("getChat", body.decode()))
            self.reply(200, {"ok": True, "result": {"id": -1001234, "type": "channel"}})
            return
        if method == "sendDocument":
            fields = parse_multipart(self.headers.get("Content-Type", ""), body)
            server.message_id += 1
            server.calls.append(("sendDocument", fields))
            self.reply(200, {"ok": True, "result": {"message_id": server.message_id}})
            return
        self.reply(404, {"ok": False, "error_code": 404, "description": "Not Found"})

    def reply(self, status, value):
        data = json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def parse_multipart(content_type, body):
    boundary = content_type.split("boundary=", 1)[1].strip().strip('"').encode()
    fields = {}
    for part in body.split(b"--" + boundary):
        if b"\r\n\r\n" not in part:
            continue
        head, data = part.split(b"\r\n\r\n", 1)
        if data.endswith(b"\r\n"):
            data = data[:-2]
        disposition = next((line for line in head.decode(errors="replace").split("\r\n") if line.lower().startswith("content-disposition")), "")
        name = disposition.split('name="', 1)[1].split('"', 1)[0]
        filename = disposition.split('filename="', 1)[1].split('"', 1)[0] if 'filename="' in disposition else None
        fields[name] = {"filename": filename, "data": data} if filename else data.decode()
    return fields


class Fixture:
    def __init__(self, root):
        self.root = Path(root)
        self.repository = self.root / "repo"
        self.repository.mkdir()
        run(self.repository, "init", "-q")
        run(self.repository, "config", "user.name", "test")
        run(self.repository, "config", "user.email", "test@example.com")
        (self.repository / "buildbox").mkdir()
        shutil.copy(HERE / "ed25519-sign.swift", self.repository / "buildbox" / "ed25519-sign.swift")
        self.key = self.root / "ed25519_private_seed.txt"
        signer = publish.Signer(str(self.repository), str(self.key), "", TOOLS)
        self.public_key = signer.run("generate", str(self.key))
        self.write("Telegram-Mac/Info.plist", plistlib.dumps({"CFBundleVersion": "100", "SUPublicEDKey": self.public_key}))
        self.write_strings(["Chat.Title", "Chat.Members_countable", "Chat.Members_one"])
        self.write("packages/Loom/Sources/LoomCore/Document.swift", b"let formatVersion = 8\n")
        self.write("packages/Loom/Sources/LoomCore/README.md", b"docs\n")
        self.write("packages/LoomTelegram/Sources/LoomTelegram/TelegramLibraries.swift", b"let declarations = []\n")
        self.write("packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom", b"component Card { }\n")
        self.write("packages/LoomTelegram/Sources/LoomTelegram/Resources/families/chat.loom", b"component ChatCard { }\n")
        self.write("packages/ChatUI/Sources/ChatUI/Loom/chat.info.loom", b'Screen { Text(l10n("Chat.Title")) Text(l10nPlural("Chat.Members", 2)) }\n')
        self.write("packages/ChatUI/Sources/ChatUI/Loom/chat.row.loom", b"Screen { }\n")
        self.write("packages/ChatUI/Sources/ChatUI/Loom/chat.drawn.part.loom", b"component Part { }\n")
        self.write("packages/AuthUI/Sources/AuthUI/Loom/auth.phone.loom", b"Screen { }\n")
        self.write("packages/WalletUI/Sources/WalletUI/Loom/wallet.send.loom", b"meta sensitive = true\nScreen { }\n")
        self.commit("baseline")
        self.app = self.root / "Telegram.app"
        abi = publish.abi_of(publish.abi_inputs(str(self.repository)))
        self.write_app(abi, {"chat.info": b"chat-v1", "chat.row": b"row-v1", "auth.phone": b"auth-v1", "wallet.send": b"wallet-v1"})
        self.compiled = self.root / "compiled"
        self.compile({"chat.info": b"chat-v1", "chat.row": b"row-v1", "auth.phone": b"auth-v1", "wallet.send": b"wallet-v1"})
        self.state = self.root / "state"

    def write(self, path, data):
        target = self.repository / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)

    def write_strings(self, keys, values=None):
        text = "﻿" + "".join('"%s" = "%s";\n' % (key, (values or {}).get(key, "text")) for key in keys)
        self.write("Telegram-Mac/en.lproj/Localizable.strings", text.encode("utf-16-le"))

    def commit(self, message):
        run(self.repository, "add", "-A")
        run(self.repository, "commit", "-q", "--allow-empty", "-m", message)
        return run(self.repository, "rev-parse", "HEAD")

    def write_app(self, abi, screens, flavour="beta", features=None, skins=None):
        contents = self.app / "Contents"
        if self.app.exists():
            shutil.rmtree(self.app)
        (contents / "Resources").mkdir(parents=True)
        for identifier, data in (skins or {}).items():
            (contents / "Resources" / "OfficialSkins").mkdir(exist_ok=True)
            (contents / "Resources" / "OfficialSkins" / (identifier + ".tgskin")).write_bytes(data)
        info = {"CFBundleVersion": "100", "TGLoomABI": abi, "TGLoomFlavour": flavour}
        if features is not None:
            info["TGLoomUpdateFeatures"] = list(features)
        (contents / "Info.plist").write_bytes(plistlib.dumps(info))
        for identifier, data in screens.items():
            package = {"chat": "ChatUI", "auth": "AuthUI", "wallet": "WalletUI"}[identifier.split(".")[0]]
            folder = contents / "Resources" / ("%s_%s.bundle" % (package, package)) / "Contents" / "Resources" / "Loom"
            folder.mkdir(parents=True, exist_ok=True)
            (folder / (identifier + ".loomb")).write_bytes(data)
            (folder / (identifier + ".loom")).write_bytes(b"source")

    def compile(self, screens):
        if self.compiled.exists():
            shutil.rmtree(self.compiled)
        for identifier, data in screens.items():
            package = {"chat": "ChatUI", "auth": "AuthUI", "wallet": "WalletUI", "new": "ChatUI"}[identifier.split(".")[0]]
            folder = self.compiled / package / "Sources" / package / "Loom"
            folder.mkdir(parents=True, exist_ok=True)
            (folder / (identifier + ".loomb")).write_bytes(data)


@unittest.skipUnless(shutil.which("xcrun"), "the publisher signs with a helper built by xcrun swiftc (CryptoKit): needs a Mac")
class LoomPublishTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.fixture = Fixture(self.directory.name)
        self.server = http.server.HTTPServer(("127.0.0.1", 0), FakeBotAPI)
        self.server.calls = []
        self.server.message_id = 40
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.environment = {
            "bot_id": "123",
            "bot_token": "secret",
            "loom_files_updates_id": "-1001234",
            "loom_files_updates_nam": "loom_test",
            "LOOM_BOT_API": "http://127.0.0.1:%d" % self.server.server_address[1],
            "SPARKLE_ED_KEY_FILE": str(self.fixture.key),
            "TELEGRAM_SHIP_STATE_DIR": str(self.fixture.state),
            "LOOM_SIGN_CACHE": TOOLS,
        }
        self.saved = {name: os.environ.get(name) for name in list(self.environment) + ["LOOM_PUBLISH_DRY_RUN", "CI_PROJECT_ID", "LOOM_PUBLIC_KEY"]}
        os.environ.update(self.environment)
        for name in ("LOOM_PUBLISH_DRY_RUN", "CI_PROJECT_ID", "LOOM_PUBLIC_KEY"):
            os.environ.pop(name, None)

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        for name, value in self.saved.items():
            if value is None:
                os.environ.pop(name, None)
            else:
                os.environ[name] = value
        self.directory.cleanup()

    def main(self, *arguments):
        out = io.StringIO()
        error = io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(error):
            status = publish.main(["--repository", str(self.fixture.repository)] + list(arguments))
        return status, out.getvalue() + error.getvalue()

    def sent(self):
        return [fields for method, fields in self.server.calls if method == "sendDocument"]

    def signed_index(self, document):
        content, signature = publish.document_content(document)
        signer = publish.Signer(str(self.fixture.repository), str(self.fixture.key), self.fixture.public_key, TOOLS)
        signer.verify(content, signature)
        return json.loads(content)

    def verify(self, data, signature):
        publish.Signer(str(self.fixture.repository), str(self.fixture.key), self.fixture.public_key, TOOLS).verify(data, signature)

    def publish_baseline(self, tag="Beta"):
        out = Path(self.directory.name) / ("out-baseline-%s" % tag.lower())
        status, output = self.main("--out", str(out), "collect", "--tag", tag, "--app", str(self.fixture.app))
        self.assertEqual(status, 0, output)
        status, output = self.main("--out", str(out), "baseline", "--snapshot", str(out / "app-snapshot.json"))
        self.assertEqual(status, 0, output)
        return out

    def publish_update(self, *extra, flavour="beta"):
        out = Path(self.directory.name) / ("out-update-%d" % len(self.server.calls))
        return self.main("--out", str(out), "update", "--flavour", flavour, "--compiled", str(self.fixture.compiled), *extra)

    def named(self, name):
        return [fields for fields in self.sent() if fields["document"]["filename"] == name]

    def state_file(self, *parts):
        return self.fixture.state / "local" / "loom" / Path(*parts)

    def test_stamp_writes_the_abi_and_only_host_files_change_it(self):
        plist = Path(self.directory.name) / "Info.plist"
        plist.write_bytes(plistlib.dumps({"CFBundleVersion": "100"}))
        status, output = self.main("stamp", "--flavour", "Beta", str(plist))
        self.assertEqual(status, 0, output)
        stamped = plistlib.loads(plist.read_bytes())
        abi = stamped["TGLoomABI"]
        self.assertEqual((stamped["TGLoomFlavour"], len(abi)), ("beta", 64))
        self.fixture.write("packages/ChatUI/Sources/ChatUI/Loom/chat.info.loom", b"Screen { Text(\"x\") }\n")
        self.fixture.write("packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom", b"component Card { Text(\"y\") }\n")
        self.fixture.write("packages/LoomTelegram/Sources/LoomTelegram/Resources/families/chat.loom", b"component ChatCard { Text(\"y\") }\n")
        self.fixture.write("packages/Loom/Sources/LoomCore/README.md", b"more docs\n")
        self.fixture.commit("content")
        self.assertEqual(publish.abi_of(publish.abi_inputs(str(self.fixture.repository))), abi)
        self.fixture.write("packages/LoomTelegram/Sources/LoomTelegram/TelegramLibraries.swift", b"let declarations = [chat]\n")
        self.fixture.commit("host")
        self.assertNotEqual(publish.abi_of(publish.abi_inputs(str(self.fixture.repository))), abi)

    def test_abi_uses_pinned_loom_sources_and_preserves_in_tree_abi(self):
        repository = self.fixture.repository
        engine = repository / "packages/Loom"
        inputs = publish.abi_inputs(str(repository))
        run(repository, "rm", "-r", "--cached", "packages/Loom")
        run(engine, "init", "-q")
        run(engine, "add", "Sources")
        run(engine, "-c", "user.name=test", "-c", "user.email=test@example.com", "commit", "-qm", "engine")
        pin = run(engine, "rev-parse", "HEAD")
        run(repository, "update-index", "--add", "--cacheinfo", f"160000,{pin},packages/Loom")
        run(repository, "commit", "-qm", "pin engine")
        self.assertEqual(publish.abi_inputs(str(repository)), inputs)

        self.fixture.write("packages/Loom/Sources/LoomCore/Document.swift", b"let formatVersion = 9\n")
        run(engine, "add", "Sources")
        run(engine, "-c", "user.name=test", "-c", "user.email=test@example.com", "commit", "-qm", "engine change")
        self.assertEqual(publish.abi_inputs(str(repository)), inputs)

        run(repository, "update-index", "--add", "--cacheinfo", f"160000,{run(engine, 'rev-parse', 'HEAD')},packages/Loom")
        run(repository, "commit", "-qm", "bump engine")
        self.assertNotEqual(publish.abi_inputs(str(repository)), inputs)

    def test_official_skin_signature_requires_the_skin_domain_and_exact_file(self):
        folder = self.fixture.repository / "skins" / "OfficialSkins"
        folder.mkdir(parents=True)
        package = folder / "desktop.tgskin"
        package.write_bytes(b'{"screens":{"drawer":"Text(1)"}}')
        status, output = self.main("sign-skins", str(folder))
        self.assertEqual(status, 0, output)
        raw = (folder / "desktop.tgskin.sig").read_bytes()
        self.assertEqual(len(raw), 64)
        signature = base64.b64encode(raw).decode()
        payload = b"Telegram macOS Official Skin v1\0" + package.read_bytes()
        self.verify(payload, signature)
        with self.assertRaises(publish.PublishError):
            self.verify(package.read_bytes(), signature)
        with self.assertRaises(publish.PublishError):
            self.verify(payload + b" ", signature)
        self.assertEqual(self.sent(), [])

    def test_official_skin_signing_refuses_a_stale_or_ungated_package(self):
        folder = self.fixture.repository / "skins" / "OfficialSkins"
        folder.mkdir(parents=True)
        source = self.fixture.repository / "skins" / "desktop"
        source.mkdir()
        (source / "skin.json").write_text('{"manifest": {"id": "desktop"}}')
        for name in ("skins/pack.py", "tools/skins/contracts.py", "packages/LoomTelegram/Sources/LoomTelegram/Resources/contracts.json"):
            (self.fixture.repository / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(HERE.parent / name, self.fixture.repository / name)
        contracts = runpy.run_path(str(HERE.parent / "tools/skins/contracts.py"))["read_contracts"]
        checked = len(contracts(HERE.parent / "packages/LoomTelegram/Sources/LoomTelegram/Resources/contracts.json"))
        report = json.dumps({"passed": True, "conditional": {}, "checked": checked})
        for name, text in (("tools/loom/loom", "#!/bin/sh\nif [ \"$1\" = contract-test ]; then echo '%s'; fi\n" % report),
                           ("tools/skins/contract-coverage.json", '{"builtin": {}}')):
            (self.fixture.repository / name).parent.mkdir(parents=True, exist_ok=True)
            (self.fixture.repository / name).write_text(text)
        (self.fixture.repository / "tools/loom/loom").chmod(0o755)
        package = folder / "desktop.tgskin"
        package.write_bytes(b'{"stale": true}')
        status, output = self.main("sign-skins", str(folder))
        self.assertNotEqual(status, 0)
        self.assertIn("goldens", output)
        (self.fixture.repository / "skins" / "goldens").mkdir()
        (self.fixture.repository / "skins" / "goldens" / "desktop.json").write_text("{}")
        status, output = self.main("sign-skins", str(folder))
        self.assertNotEqual(status, 0)
        self.assertIn("not packed", output)
        self.assertFalse((folder / "desktop.tgskin.sig").exists())
        subprocess.run([sys.executable, "-B", str(self.fixture.repository / "skins" / "pack.py"), str(source)], check=True)
        status, output = self.main("sign-skins", str(folder))
        self.assertEqual(status, 0, output)
        self.assertTrue((folder / "desktop.tgskin.sig").exists())

    def test_baseline_then_update_publish_signed_archives_and_a_signed_index(self):
        self.publish_baseline()
        sent = self.sent()
        self.assertEqual([fields["document"]["filename"] for fields in sent], ["loom-beta-100-sources.zip", "loom-index-beta.json", "loom-index.json"])
        self.assertEqual(sent[0]["chat_id"], "-1001234")
        self.assertTrue(sent[0]["caption"].startswith("#loom_beta Loom beta 100: baseline"), sent[0]["caption"])
        self.assertTrue(sent[1]["caption"].startswith("#loomindex_beta Loom index: beta 100 baseline"), sent[1]["caption"])
        self.assertNotIn("#loomindex_", sent[2]["caption"])
        sources = zipfile.ZipFile(io.BytesIO(sent[0]["document"]["data"]))
        manifest = json.loads(sources.read("manifest.json"))
        self.assertEqual((manifest["format"], manifest["revision"], manifest["appBuild"]), ("telegram-loom-sources-v1", 0, "100"))
        self.assertIn("sources/packages/ChatUI/Sources/ChatUI/Loom/chat.info.loom", sources.namelist())
        self.assertIn("sources/packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom", sources.namelist())
        self.assertIn("sources/packages/LoomTelegram/Sources/LoomTelegram/Resources/families/chat.loom", sources.namelist())
        index = self.signed_index(sent[1]["document"]["data"])
        build = index["builds"][0]
        self.assertEqual((index["format"], index["flavour"], build["flavour"], build["appBuild"], build["baseline"]["message"]), ("telegram-loom-index-v1", "beta", "beta", "100", 41))
        self.assertGreater(index["sequence"], 0)
        self.assertEqual(self.signed_index(sent[2]["document"]["data"])["builds"], index["builds"])
        self.verify(sent[0]["document"]["data"], build["baseline"]["signature"])

        self.fixture.compile({"chat.info": b"chat-v2", "chat.row": b"row-v1", "auth.phone": b"auth-v2", "wallet.send": b"wallet-v2", "new.screen": b"new"})
        status, output = self.publish_update()
        self.assertEqual(status, 0, output)
        self.assertIn("protected", output)
        self.assertIn("sensitive", output)
        self.assertIn("new screen", output)
        archive_fields, sources_fields, index_fields, legacy_fields = self.sent()[3:]
        archive = archive_fields["document"]["data"]
        index = self.signed_index(index_fields["document"]["data"])
        update = index["builds"][0]["update"]
        self.assertEqual([fields["document"]["filename"] for fields in self.sent()[3:]],
                         ["loom-beta-100-r%d.zip" % update["revision"], "loom-beta-100-r%d-sources.zip" % update["revision"], "loom-index-beta.json", "loom-index.json"])
        self.assertGreater(index["sequence"], self.signed_index(self.sent()[1]["document"]["data"])["sequence"])
        self.assertEqual(self.signed_index(legacy_fields["document"]["data"])["builds"], index["builds"])
        self.verify(archive, update["signature"])
        self.assertEqual((update["message"], update["size"], update["sha256"], update["files"]), (44, len(archive), publish.sha256(archive), 1))
        self.assertTrue(archive_fields["caption"].startswith("#loom_beta Loom beta 100 r%d: 1 screen" % update["revision"]), archive_fields["caption"])
        self.assertTrue(index_fields["caption"].startswith("#loomindex_beta Loom index: beta 100 r%d" % update["revision"]), index_fields["caption"])
        revision_sources = sources_fields["document"]["data"]
        self.verify(revision_sources, update["sources"]["signature"])
        self.assertEqual((update["sources"]["message"], update["sources"]["revision"], update["sources"]["size"], update["sources"]["sha256"]),
                         (45, update["revision"], len(revision_sources), publish.sha256(revision_sources)))
        sources_package = zipfile.ZipFile(io.BytesIO(revision_sources))
        sources_manifest = json.loads(sources_package.read("manifest.json"))
        self.assertEqual((sources_manifest["format"], sources_manifest["kind"], sources_manifest["flavour"], sources_manifest["appBuild"], sources_manifest["revision"], sources_manifest["abi"]),
                         ("telegram-loom-sources-v1", "revision", "beta", "100", update["revision"], index["builds"][0]["abi"]))
        self.assertEqual(sources_manifest["files"], [{"id": "chat.info", "sha256": publish.sha256(b"chat-v2"), "size": 7}])
        self.assertIn("sources/packages/ChatUI/Sources/ChatUI/Loom/chat.info.loom", sources_package.namelist())
        self.assertIn("sources/packages/ChatUI/Sources/ChatUI/Loom/chat.drawn.part.loom", sources_package.namelist())
        package = zipfile.ZipFile(io.BytesIO(archive))
        self.assertEqual(package.namelist(), ["manifest.json", "chat.info.loomb"])
        manifest = json.loads(package.read("manifest.json"))
        self.assertEqual((manifest["format"], manifest["flavour"], manifest["appBuild"], manifest["revision"], manifest["abi"]),
                         ("telegram-loom-update-v1", "beta", "100", update["revision"], index["builds"][0]["abi"]))
        self.assertEqual(manifest["files"], [{"id": "chat.info", "sha256": publish.sha256(b"chat-v2"), "size": 7}])
        self.assertEqual(package.read("chat.info.loomb"), b"chat-v2")

        status, output = self.publish_update()
        self.assertEqual((status, len(self.sent())), (0, 7), output)
        self.assertIn("already has these screens", output)

        status, output = self.publish_update("--revert")
        self.assertEqual(status, 0, output)
        self.assertEqual([fields["document"]["filename"] for fields in self.sent()[7:]][1:], ["loom-index-beta.json", "loom-index.json"])
        revert = self.signed_index(self.sent()[-2]["document"]["data"])["builds"][0]["update"]
        self.assertGreater(revert["revision"], update["revision"])
        self.assertTrue(revert["revert"])
        self.assertNotIn("sources", revert)
        self.assertEqual(zipfile.ZipFile(io.BytesIO(self.sent()[-3]["document"]["data"])).namelist(), ["manifest.json"])

    def test_a_host_contract_change_needs_an_app_build(self):
        self.publish_baseline()
        self.assertEqual(self.main("check-update-abi", "--flavour", "beta"), (0, ""))
        self.fixture.write("packages/Loom/Sources/LoomCore/Document.swift", b"let formatVersion = 9\n")
        self.fixture.commit("engine")
        preflight = self.main("check-update-abi", "--flavour", "beta", "--build", "100")
        self.fixture.compile({"chat.info": b"chat-v2"})
        status, output = self.publish_update()
        self.assertEqual(preflight, (status, output))
        self.assertEqual(status, publish.NEEDS_APP_BUILD, output)
        self.assertIn("needs a new app build", output)
        self.assertIn("packages/Loom/Sources/LoomCore/Document.swift", output)
        self.assertEqual(len(self.sent()), 3)

    def test_strings_the_build_lacks_need_an_app_build(self):
        self.publish_baseline()
        self.fixture.write("packages/ChatUI/Sources/ChatUI/Loom/chat.info.loom", b'Screen { Text(l10n("Chat.Subtitle")) }\n')
        self.fixture.commit("text")
        self.fixture.compile({"chat.info": b"chat-v2"})
        status, output = self.publish_update()
        self.assertEqual(status, publish.NEEDS_APP_BUILD, output)
        self.assertIn("Chat.Subtitle", output)

    def taking_new_screens(self):
        abi = publish.abi_of(publish.abi_inputs(str(self.fixture.repository)))
        self.fixture.write_app(abi, {"chat.info": b"chat-v1", "chat.row": b"row-v1", "auth.phone": b"auth-v1", "wallet.send": b"wallet-v1"}, features=publish.UPDATE_FEATURES)
        self.publish_baseline()

    def update_manifest(self):
        archive = zipfile.ZipFile(io.BytesIO(self.sent()[3]["document"]["data"]))
        return archive, json.loads(archive.read("manifest.json"))

    def test_the_stamp_names_what_the_build_takes_from_updates(self):
        plist = Path(self.directory.name) / "Features.plist"
        plist.write_bytes(plistlib.dumps({"CFBundleVersion": "100"}))
        self.assertEqual(self.main("stamp", "--flavour", "beta", str(plist))[0], 0)
        self.assertEqual(plistlib.loads(plist.read_bytes())["TGLoomUpdateFeatures"], ["addedScreens", "strings", "skins"])

    def test_a_build_that_takes_new_screens_gets_them_with_the_strings_they_need(self):
        self.taking_new_screens()
        self.fixture.write("packages/ChatUI/Sources/ChatUI/Loom/chat.digest.loom", b'Screen { Text(l10n("Chat.Digest")); Text(l10nPlural("Chat.Stories", 2)) }\n')
        self.fixture.write("packages/ChatUI/Sources/ChatUI/Loom/chat.secret.loom", b"meta sensitive = true\nScreen { }\n")
        self.fixture.write("packages/AuthUI/Sources/AuthUI/Loom/auth.extra.loom", b"Screen { }\n")
        self.fixture.write_strings(["Chat.Title", "Chat.Members_countable", "Chat.Members_one", "Chat.Digest", "Chat.Stories_one", "Chat.Stories_other"],
                                   {"Chat.Digest": 'Your \\"digest\\"', "Chat.Stories_other": "%d stories"})
        self.fixture.commit("digest")
        self.fixture.compile({"chat.info": b"chat-v1", "chat.row": b"row-v1", "auth.phone": b"auth-v1", "wallet.send": b"wallet-v1",
                              "chat.digest": b"digest", "chat.secret": b"secret", "auth.extra": b"extra"})
        status, output = self.publish_update()
        self.assertEqual(status, 0, output)
        self.assertIn("chat.secret (sensitive", output)
        self.assertIn("auth.extra (protected", output)
        archive, manifest = self.update_manifest()
        self.assertEqual(manifest["files"], [{"id": "chat.digest", "sha256": publish.sha256(b"digest"), "size": 6, "added": True}])
        self.assertEqual(manifest["strings"], {"Chat.Digest": 'Your "digest"', "Chat.Stories_one": "text", "Chat.Stories_other": "%d stories"})
        self.assertFalse(manifest["revert"])
        self.assertEqual(archive.namelist(), ["manifest.json", "chat.digest.loomb"])
        self.assertIn("(1 new), 3 strings", self.sent()[3]["caption"])
        sources = json.loads(zipfile.ZipFile(io.BytesIO(self.sent()[4]["document"]["data"])).read("manifest.json"))
        self.assertNotIn("strings", sources)

    def test_an_older_build_still_needs_an_app_build_for_new_strings_and_skips_new_screens(self):
        self.publish_baseline()
        self.fixture.write("packages/ChatUI/Sources/ChatUI/Loom/chat.digest.loom", b"Screen { }\n")
        self.fixture.commit("digest")
        self.fixture.compile({"chat.info": b"chat-v1", "chat.row": b"row-v1", "auth.phone": b"auth-v1", "wallet.send": b"wallet-v1", "chat.digest": b"digest"})
        status, output = self.publish_update()
        self.assertIn("chat.digest (new screen: beta 100 takes new screens only with an app build)", output)
        self.assertEqual(status, publish.NEEDS_APP_BUILD, output)
        self.assertIn("takes no new screens from updates (chat.digest)", output)

    def skins_folder(self, skins, signed=True):
        folder = Path(tempfile.mkdtemp(prefix="skins-", dir=self.directory.name))
        for identifier, data in skins.items():
            (folder / (identifier + ".tgskin")).write_bytes(data)
            if signed:
                (folder / (identifier + ".tgskin.sig")).write_bytes(b"s" * 64)
        return folder

    def test_changed_official_skins_ship_signed_and_unchanged_ones_stay_bundled(self):
        abi = publish.abi_of(publish.abi_inputs(str(self.fixture.repository)))
        self.fixture.write_app(abi, {"chat.info": b"chat-v1", "chat.row": b"row-v1", "auth.phone": b"auth-v1", "wallet.send": b"wallet-v1"},
                               features=publish.UPDATE_FEATURES, skins={"desktop": b"desktop-v1", "flat": b"flat-v1"})
        self.publish_baseline()
        status, output = self.publish_update("--skins", str(self.skins_folder({"desktop": b"desktop-v2", "flat": b"flat-v1"}, signed=False)))
        self.assertEqual(status, 1, output)
        self.assertIn("desktop skin is not signed", output)
        status, output = self.publish_update("--skins", str(self.skins_folder({"desktop": b"desktop-v2", "flat": b"flat-v1"})))
        self.assertEqual(status, 0, output)
        archive, manifest = self.update_manifest()
        self.assertEqual(manifest["skins"], [{"id": "desktop", "sha256": publish.sha256(b"desktop-v2"), "size": 10}])
        self.assertEqual((manifest["files"], manifest["revert"]), ([], False))
        self.assertEqual(archive.namelist(), ["manifest.json", "skins/desktop.tgskin", "skins/desktop.tgskin.sig"])
        self.assertEqual(archive.read("skins/desktop.tgskin.sig"), b"s" * 64)
        self.assertIn("skin desktop", self.sent()[3]["caption"])
        status, output = self.publish_update("--skins", str(self.skins_folder({"desktop": b"desktop-v2", "flat": b"flat-v1"})))
        self.assertIn("already has these screens", output)

    def test_an_older_build_skips_skins(self):
        abi = publish.abi_of(publish.abi_inputs(str(self.fixture.repository)))
        self.fixture.write_app(abi, {"chat.info": b"chat-v1", "chat.row": b"row-v1", "auth.phone": b"auth-v1", "wallet.send": b"wallet-v1"}, skins={"desktop": b"desktop-v1"})
        self.publish_baseline()
        status, output = self.publish_update("--skins", str(self.skins_folder({"desktop": b"desktop-v2"})))
        self.assertEqual(status, 0, output)
        self.assertIn("skipping skins desktop", output)
        self.assertIn("nothing to publish", output)

    def test_changed_english_ships_without_a_screen_change(self):
        self.taking_new_screens()
        self.fixture.write_strings(["Chat.Title", "Chat.Members_countable", "Chat.Members_one"], {"Chat.Title": "Chat info"})
        self.fixture.write("packages/ChatUI/Sources/ChatUI/Loom/chat.info.loom", b'Screen { Text(l10n("Chat.Title")) }\n')
        self.fixture.commit("english")
        status, output = self.publish_update()
        self.assertEqual(status, 0, output)
        archive, manifest = self.update_manifest()
        self.assertEqual((manifest["files"], manifest["strings"], manifest["revert"]), ([], {"Chat.Title": "Chat info"}, False))
        self.assertIn("strings or skins only", self.sent()[3]["caption"])
        status, output = self.publish_update()
        self.assertIn("already has these screens", output)
        status, output = self.publish_update("--revert")
        self.assertEqual(status, 0, output)
        reverted = json.loads(zipfile.ZipFile(io.BytesIO(self.sent()[-3]["document"]["data"])).read("manifest.json"))
        self.assertTrue(reverted["revert"])
        self.assertNotIn("strings", reverted)

    def test_a_dry_run_prepares_everything_and_sends_nothing(self):
        self.publish_baseline()
        os.environ["LOOM_PUBLISH_DRY_RUN"] = "1"
        self.fixture.compile({"chat.info": b"chat-v2", "chat.row": b"row-v2"})
        out = Path(self.directory.name) / "dry"
        status, output = self.main("--out", str(out), "update", "--flavour", "beta", "--compiled", str(self.fixture.compiled))
        self.assertEqual(status, 0, output)
        self.assertEqual(len(self.sent()), 3)
        report = json.loads((out / "report.json").read_text())
        self.assertEqual((report["dryRun"], report["screens"], len(report["sent"])), (True, ["chat.info", "chat.row"], 4))
        self.assertEqual([item["file"] for item in report["sent"]][2:], ["loom-index-beta.json", "loom-index.json"])
        entry = self.signed_index((out / "loom-index-beta.json").read_bytes())["builds"][0]["update"]
        self.verify(Path(report["archive"]).read_bytes(), entry["signature"])
        self.verify(Path(report["sources"]).read_bytes(), entry["sources"]["signature"])
        self.assertFalse(self.state_file("beta", "100", "update.json").exists())
        self.assertNotIn("update", json.loads(self.state_file("beta", "index.json").read_text())["builds"][0])

    def test_each_flavour_keeps_its_own_index_and_never_touches_anothers(self):
        self.publish_baseline()
        beta_state = self.state_file("beta", "index.json").read_bytes()
        beta_posted = self.named("loom-index-beta.json")
        abi = publish.abi_of(publish.abi_inputs(str(self.fixture.repository)))
        self.fixture.write_app(abi, {"chat.info": b"chat-v1", "chat.row": b"row-v1", "auth.phone": b"auth-v1", "wallet.send": b"wallet-v1"}, flavour="stable")
        self.publish_baseline("Stable")
        self.assertEqual(self.state_file("beta", "index.json").read_bytes(), beta_state)
        self.assertEqual(self.named("loom-index-beta.json"), beta_posted)
        stable = self.signed_index(self.named("loom-index-stable.json")[-1]["document"]["data"])
        self.assertEqual((stable["flavour"], [(build["flavour"], build["appBuild"]) for build in stable["builds"]]), ("stable", [("stable", "100")]))
        self.assertTrue(self.named("loom-index-stable.json")[-1]["caption"].startswith("#loomindex_stable Loom index: stable 100 baseline"))
        self.assertEqual(self.named("loom-stable-100-sources.zip")[0]["caption"].split(" ")[0], "#loom_stable")
        legacy = self.signed_index(self.sent()[-1]["document"]["data"])
        self.assertEqual(self.sent()[-1]["document"]["filename"], "loom-index.json")
        self.assertEqual([(build["flavour"], build["appBuild"]) for build in legacy["builds"]], [("beta", "100"), ("stable", "100")])

        stable_state = self.state_file("stable", "index.json").read_bytes()
        self.fixture.compile({"chat.info": b"chat-v2", "chat.row": b"row-v1", "auth.phone": b"auth-v1", "wallet.send": b"wallet-v1"})
        status, output = self.publish_update()
        self.assertEqual(status, 0, output)
        self.assertEqual(self.state_file("stable", "index.json").read_bytes(), stable_state)
        beta = self.signed_index(self.named("loom-index-beta.json")[-1]["document"]["data"])
        self.assertEqual([build["flavour"] for build in beta["builds"]], ["beta"])
        self.assertIn("update", beta["builds"][0])
        self.assertNotIn("update", self.signed_index(self.named("loom-index-stable.json")[-1]["document"]["data"])["builds"][0])
        for fields in self.sent():
            name = fields["document"]["filename"]
            if name.startswith("loom-beta-") or name.startswith("loom-stable-"):
                self.assertTrue(fields["caption"].startswith("#loom_" + name.split("-")[1] + " Loom " + name.split("-")[1] + " "), fields["caption"])

        status, output = self.publish_update(flavour="stable")
        self.assertEqual(status, 0, output)
        self.assertEqual(self.signed_index(self.named("loom-index-beta.json")[-1]["document"]["data"]), beta)
        stable = self.signed_index(self.named("loom-index-stable.json")[-1]["document"]["data"])
        manifest = json.loads(zipfile.ZipFile(io.BytesIO(self.named("loom-stable-100-r%d.zip" % stable["builds"][0]["update"]["revision"])[0]["document"]["data"])).read("manifest.json"))
        self.assertEqual((manifest["flavour"], [build["flavour"] for build in stable["builds"]]), ("stable", ["stable"]))

    def test_a_machine_without_another_flavours_state_still_posts_a_complete_index_for_its_own(self):
        self.publish_baseline()
        os.environ["TELEGRAM_SHIP_STATE_DIR"] = str(Path(self.directory.name) / "other-machine")
        abi = publish.abi_of(publish.abi_inputs(str(self.fixture.repository)))
        self.fixture.write_app(abi, {"chat.info": b"chat-v1", "chat.row": b"row-v1", "auth.phone": b"auth-v1", "wallet.send": b"wallet-v1"}, flavour="stable")
        self.publish_baseline("Stable")
        self.assertEqual([build["flavour"] for build in self.signed_index(self.named("loom-index-stable.json")[-1]["document"]["data"])["builds"]], ["stable"])
        self.assertEqual([build["flavour"] for build in self.signed_index(self.named("loom-index-beta.json")[-1]["document"]["data"])["builds"]], ["beta"])
        self.assertEqual(len(self.named("loom-index-beta.json")), 1)

    def test_the_legacy_index_can_be_turned_off_and_old_state_is_migrated(self):
        state = self.state_file()
        state.mkdir(parents=True)
        legacy_build = {"flavour": "stable", "appBuild": "90", "abi": "x" * 64}
        (state / "index.json").write_text(json.dumps({"format": publish.INDEX_FORMAT, "builds": [{"flavour": "beta", "appBuild": "99", "abi": "y" * 64}, legacy_build]}))
        os.environ["LOOM_PUBLISH_LEGACY_INDEX"] = "0"
        try:
            self.publish_baseline()
        finally:
            os.environ.pop("LOOM_PUBLISH_LEGACY_INDEX")
        self.assertEqual([fields["document"]["filename"] for fields in self.sent()], ["loom-beta-100-sources.zip", "loom-index-beta.json"])
        beta = self.signed_index(self.sent()[-1]["document"]["data"])
        self.assertEqual([build["appBuild"] for build in beta["builds"]], ["99", "100"])
        self.assertEqual(publish.flavour_index(str(state), "stable")["builds"], [legacy_build])
        self.assertEqual([build["flavour"] for build in json.loads((state / "index.json").read_text())["builds"]], ["beta", "beta", "stable"])

    def test_a_key_that_is_not_the_apps_update_key_is_refused(self):
        other = Path(self.directory.name) / "other.txt"
        publish.Signer(str(self.fixture.repository), str(other), "", TOOLS).run("generate", str(other))
        os.environ["SPARKLE_ED_KEY_FILE"] = str(other)
        out = Path(self.directory.name) / "out"
        self.main("--out", str(out), "collect", "--tag", "Beta", "--app", str(self.fixture.app))
        status, output = self.main("--out", str(out), "baseline", "--snapshot", str(out / "app-snapshot.json"))
        self.assertEqual(status, 1)
        self.assertIn("is not the app's update key", output)
        self.assertEqual(self.sent(), [])

    def test_sources_archives_refuse_what_the_app_would_refuse(self):
        root = Path(self.directory.name)
        good = root / "good.loom"
        good.write_bytes(b"Screen { }\n")
        manifest = {"format": publish.SOURCES_FORMAT}
        self.assertTrue(zipfile.ZipFile(io.BytesIO(publish.pack_sources(manifest, {"packages/A/Sources/A/Loom/a.loom": str(good)}))).namelist())
        for path in ["packages/A/../a.loom", "packages/.hidden/a.loom", "packages/A b/a.loom", "packages//a.loom", "x" * 241]:
            with self.assertRaises(publish.PublishError, msg=path):
                publish.pack_sources(manifest, {path: str(good)})
        large = root / "large.loom"
        large.write_bytes(b"x" * (publish.MAX_FILE + 1))
        with self.assertRaises(publish.PublishError):
            publish.pack_sources(manifest, {"packages/A/Sources/A/Loom/a.loom": str(large)})

    def test_archives_refuse_paths_and_mismatched_files(self):
        manifest = {"files": [{"id": "../evil", "sha256": publish.sha256(b"x"), "size": 1}]}
        with self.assertRaises(publish.PublishError):
            publish.pack_update(manifest, {"../evil": b"x"})
        manifest = {"files": [{"id": "chat.info", "sha256": publish.sha256(b"x"), "size": 1}]}
        with self.assertRaises(publish.PublishError):
            publish.pack_update(manifest, {"chat.info": b"y"})


class LoomPublishStringsTests(unittest.TestCase):
    def test_missing_exact_key_is_not_satisfied_by_prefixed_key(self):
        used = publish.keys_in_source('Screen { Text(l10n("Chat.New")) }')
        patterns = publish.missing_string_patterns(used, {"Chat.Title"})
        absent, shipped = publish.resolve_missing_strings(patterns, {"Chat.New_hint": "Hint"})
        self.assertEqual(absent, ["Chat.New"])
        self.assertEqual(shipped, {})

        absent, shipped = publish.resolve_missing_strings(patterns, {"Chat.New": "New", "Chat.New_hint": "Hint"})
        self.assertEqual(absent, [])
        self.assertEqual(shipped, {"Chat.New": "New"})

        plural_used = publish.keys_in_source('Screen { Text(l10nPlural("Chat.New", 2)) }')
        plural_patterns = publish.missing_string_patterns(plural_used, {"Chat.Title"})
        absent, shipped = publish.resolve_missing_strings(plural_patterns, {"Chat.New_one": "1 new", "Chat.New_other": "%d new"})
        self.assertEqual(absent, [])
        self.assertEqual(shipped, {"Chat.New_one": "1 new", "Chat.New_other": "%d new"})

    def test_commented_entries_do_not_override_live_strings(self):
        source = (
            '"Chat.Title" = "Live";\n'
            '"Chat.Link" = "https://example.org /* keep */";\n'
            '/*\n'
            '"Chat.Title" = "Old";\n'
            '"Ghost" = "ghost";\n'
            '*/\n'
            '// "Commented" = "nope";\n'
        )
        for encoding in ("utf-16", "utf-8"):
            with self.subTest(encoding=encoding):
                data = source.encode(encoding)
                self.assertEqual(publish.string_keys(data), {"Chat.Title", "Chat.Link"})
                self.assertEqual(publish.string_values(data), {
                    "Chat.Title": "Live",
                    "Chat.Link": "https://example.org /* keep */",
                })


if __name__ == "__main__":
    unittest.main()
