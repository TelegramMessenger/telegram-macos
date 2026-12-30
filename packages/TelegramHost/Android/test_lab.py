import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import zipfile

import lab
import pack


class FullApp(unittest.TestCase):
    def test_swift_and_host_bridge_must_match(self):
        libs = {"libTelegram.so": "swift", "libloomhost.so": "window"}
        symbols = {"swift": "loom_host_run\nloom_ascii_3d_new\n__errno\n", "window": "loom_host_run\n"}
        with patch.object(pack.subprocess, "check_output", side_effect=lambda command, **kw: symbols[command[-1]]):
            with self.assertRaisesRegex(SystemExit, "loom_ascii_3d_new"):
                pack.check_bridge("nm", libs)
            symbols["window"] += "loom_ascii_3d_new\n"
            pack.check_bridge("nm", libs)

    def test_entry(self):
        root = lab.manifest_for_lab(Path(__file__).with_name("AndroidManifest.xml")).getroot()
        self.assertEqual(root.get("package"), "org.telegram.loom.lab")
        self.assertFalse(any(node.tag.startswith("uses-permission") for node in root.iter()))
        name = "{http://schemas.android.com/apk/res/android}name"
        self.assertEqual([node.get(name) for node in root.findall("./application/activity[intent-filter]")],
                         ["org.telegram.loom.lab.LabActivity"])
        self.assertEqual({node.get(name).split(".")[-1] for node in root.findall("./application/service")},
                         {"ImageDecodeService", "LottieRenderService"})

    def test_second_package(self):
        with patch.dict(os.environ, LAB_SLOT="b"):
            root = lab.manifest_for_lab(Path(__file__).with_name("AndroidManifest.xml")).getroot()
            self.assertEqual(root.get("package"), "org.telegram.loom.lab.b")
            self.assertFalse(any(node.tag.startswith("uses-permission") for node in root.iter()))


    def test_startup_helper(self):
        root = lab.manifest_for_lab(Path(__file__).with_name("AndroidManifest.xml")).getroot()
        attrs = "{http://schemas.android.com/apk/res/android}"
        helper, = [e for e in root.findall("./application/activity") if e.get(attrs+"name").endswith("$Cycle")]
        self.assertEqual(helper.get(attrs+"exported"), "false")
        self.assertEqual(helper.get(attrs+"process"), ":cycle")

    def test_startup_probes(self):
        for name in lab.PROBES:
            path = lab.ROOT / name
            before = path.read_text()
            result = lab.probed(name, before)
            self.assertEqual(result.count("lab.start."), len(lab.PROBES[name]))
            self.assertEqual(before, path.read_text())

    def test_instrument_existing_source(self):
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp)
            path = next(iter(lab.PROBES))
            for base in ("tree", "src"):
                target = folder / base / path
                target.parent.mkdir(parents=True)
                target.write_bytes((lab.ROOT / path).read_bytes())
            with patch.multiple(lab, ROOT=folder / "tree", SRC=folder / "src", CACHE=folder,
                                PROBES={path: lab.PROBES[path]}), patch.object(lab, "sources", return_value={path: "100644 same"}):
                lab.mirror()
                self.assertIn("lab.start.", (folder / "src" / path).read_text())
                self.assertNotIn("lab.start.", (folder / "tree" / path).read_text())

    def test_history_fixture(self):
        import sys
        sys.path.insert(0, str(lab.ROOT / "tools/stress-chat"))
        import fixtures
        with tempfile.TemporaryDirectory() as folder, patch.object(fixtures, "media"):
            lab.history(fixtures, Path(folder))
            plan = json.loads((Path(folder) / "stress.json").read_text())
            self.assertGreaterEqual(len(plan["rows"]), 1000)
            self.assertTrue({"albums", "stickers"}.issubset({r["kind"] for r in plan["rows"]}))

    def test_incremental_inputs(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(lab, "PRODUCTS", Path(folder)):
            services = {"ImageDecodeService": ["PlatformServices"], "LottieRenderService": ["PlatformServices"]}
            (lab.PRODUCTS / "description.json").write_text(json.dumps({"targetDependencyMap": services}))
            for name, builds in [
                ("packages/Loom/Devkit/gpui/src/desktop/frame_log.rs", (False, False, False)),
                ("packages/Loom/Devkit/android/lab/LabActivity.java", (False, False, True)),
                ("packages/ChatListUI/Sources/ChatListUI/ChatListEngine.swift", (True, False, False)),
                ("packages/PlatformServices/Sources/PlatformServices/Audio.swift", (True, True, False)),
                ("packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.list.loom", (True, True, True)),
                ("tools/stress-chat/fixtures.py", (True, True, True)),
            ]:
                service = lab.service_version({name: "changed"}) != lab.service_version({})
                self.assertEqual((lab.swift_input(name), service, lab.asset_input(name)), builds, name)

    def test_swift_plan(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(lab, "CACHE", Path(folder)), \
                patch.object(lab, "PRODUCTS", Path(folder)), patch.object(lab, "run") as run, \
                patch.object(lab.shutil, "which", return_value="/swiftc"):
            source = "packages/ChatListUI/Sources/ChatListUI/ChatListEngine.swift"
            key = "C.ChatListUI-aarch64-unknown-linux-android28-release.module"
            linker = "C.Telegram-aarch64-unknown-linux-android28-release.dylib"
            module = lab.PRODUCTS / "ChatListUI.swiftmodule"
            module.write_bytes(b"original")
            graph = {"swiftCommands": {key: {"moduleName": "ChatListUI", "moduleOutputPath": str(module),
                                              "sources": [str(lab.SRC / source)]}},
                     "targetDependencyMap": {"TelegramAndroid": ["ChatListUI"]}}
            (lab.PRODUCTS / "description.json").write_text(json.dumps(graph))
            plan = lab.CACHE / "swift/release.yaml"
            plan.parent.mkdir()
            plan.write_text(f'  "{key}":\n    args: ["/swiftc","compile"]\n  "{linker}":\n    args: ["/swiftc","link"]\n')
            before, after = {source: "1"}, {source: "2"}
            self.assertFalse(lab.recompile(after, {}))
            self.assertFalse(lab.recompile({**after, "Package.swift": "1"}, before))
            run.assert_not_called()
            self.assertTrue(lab.recompile(after, before))
            self.assertEqual([call.args for call in run.call_args_list], [("/swiftc", "compile"), ("/swiftc", "link")])
            run.reset_mock()
            run.side_effect = lambda *args, **kwargs: module.write_bytes(b"new interface")
            self.assertFalse(lab.recompile(after, before))
            run.assert_called_once_with("/swiftc", "compile", cwd=lab.HOST)

    def test_native_apk_cache(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(pack, "LAB", folder), patch.dict(os.environ, LAB_BASE="one"):
            apk = Path(folder) / "apk"
            output = apk / "lib/arm64-v8a"
            output.mkdir(parents=True)
            library = Path(folder) / "libTelegram.so"
            library.write_bytes(b"first")
            host = {"libloomhost.so": Path(folder) / "libloomhost.so"}
            run = subprocess.run
            strips = []

            def command(args, **kwargs):
                if args[0] == "zip":
                    return run(args, **kwargs)
                strips.append(args[-1])
                args[-2].write_bytes(args[-1].read_bytes())

            def check():
                with zipfile.ZipFile(apk / "base.apk", "w") as archive:
                    archive.writestr("classes.dex", os.environ["LAB_BASE"])
                with patch.object(pack.subprocess, "run", command):
                    self.assertEqual(pack.lab_libraries({library.name: library, **host}, output, Path(__file__)), host)
                with zipfile.ZipFile(apk / "base.apk") as archive:
                    self.assertEqual(archive.read("classes.dex").decode(), os.environ["LAB_BASE"])
                    self.assertEqual(archive.read("lib/arm64-v8a/libTelegram.so"), library.read_bytes())

            check()
            check()
            self.assertEqual(strips, [library])
            library.write_bytes(b"replacement")
            check()
            os.environ["LAB_BASE"] = "two"
            check()
            self.assertEqual(len(strips), 3)
            self.assertEqual(len(list(Path(folder).glob("native-*.apk"))), 1)


if __name__ == "__main__":
    unittest.main()
