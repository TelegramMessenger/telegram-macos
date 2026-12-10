import importlib.util
import json
from pathlib import Path
import plistlib
import tempfile
from contextlib import nullcontext
from types import SimpleNamespace
import unittest
from unittest.mock import patch
from urllib.parse import urlparse
import xml.etree.ElementTree as XML

import build


class FrameworkTests(unittest.TestCase):
    def framework(self, root, version):
        path = root / version / "Sparkle.framework"
        (path / "Resources").mkdir(parents=True)
        (path / "Headers").mkdir()
        (path / "Resources/Info.plist").write_bytes(plistlib.dumps({"CFBundleShortVersionString": version}))
        (path / "Headers" / ("SUBasicUpdateDriver.h" if version == "1.21.0" else "SPUUpdater.h")).touch()
        return path

    def test_explicit_sparkle2_framework_is_supported(self):
        with tempfile.TemporaryDirectory() as temporary:
            framework = self.framework(Path(temporary), "2.10.1")
            self.assertEqual(build.framework_path(framework, version="2.10.1"), framework.resolve())

    def test_sparkle1_cannot_be_used_for_a_sparkle2_client(self):
        with tempfile.TemporaryDirectory() as temporary:
            framework = self.framework(Path(temporary), "1.21.0")
            with self.assertRaisesRegex(ValueError, "2.10.1"):
                build.framework_path(framework, version="2.10.1")

    def test_sparkle2_cannot_replace_unchanged_baseline_framework(self):
        with tempfile.TemporaryDirectory() as temporary:
            framework = self.framework(Path(temporary), "2.10.1")
            with self.assertRaisesRegex(ValueError, "1.21.0"):
                build.framework_path(framework, version="1.21.0")

    def test_framework_build_is_pinned_unsigned_and_isolated(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            framework = root / "derived/Build/Products/Release/Sparkle.framework"
            with patch.object(build.subprocess, "run", return_value=SimpleNamespace(returncode=0)) as run, patch.object(build, "framework_path", return_value=framework), patch.object(build, "prepare_framework_project"):
                result = build.build_sparkle2(root)
            self.assertEqual(result, framework)
            calls = [call.args[0] for call in run.call_args_list]
            self.assertFalse(any("archive" in args and args[0] == "git" for args in calls))
            command = next(args for args in calls if "xcodebuild" in args)
            self.assertIn("CODE_SIGNING_ALLOWED=NO", command)
            self.assertIn("CODE_SIGNING_REQUIRED=NO", command)
            self.assertIn("MACOSX_DEPLOYMENT_TARGET=12.0", command)
            self.assertIn(str(build.ROOT / "core-xprojects/Sparkle2/Sparkle.xcodeproj"), command)
            self.assertNotIn(str(build.ROOT / "Telegram.xcodeproj"), command)

    def test_build_refuses_wrong_runtime_before_swift_compilation(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            framework = self.framework(root, "1.21.0")
            with patch.object(build.subprocess, "run") as run:
                with self.assertRaisesRegex(ValueError, "requires Sparkle 2.10.1"):
                    build.build(root / "output", framework)
            self.assertFalse(run.called)

    def test_framework_build_keeps_module_and_manifest_caches_in_output(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            with patch.object(build.subprocess, "run", return_value=SimpleNamespace(returncode=0)) as run, patch.object(build, "framework_path"), patch.object(build, "prepare_framework_project"):
                build.build_sparkle2(root)
            invocation = next(call for call in run.call_args_list if "xcodebuild" in call.args[0])
            for key in ("CFFIXED_USER_HOME", "CLANG_MODULE_CACHE_PATH", "SWIFTPM_MODULECACHE_OVERRIDE"):
                self.assertTrue(Path(invocation.kwargs["env"][key]).is_relative_to(root))

    def project(self):
        return {"objects": {
            "root": {"isa": "PBXProject", "packageReferences": ["remote"]},
            "sparkle": {"isa": "PBXNativeTarget", "name": "Sparkle", "dependencies": ["dependency"]},
            "dependency": {"isa": "PBXTargetDependency", "target": "installer"},
            "installer": {"isa": "PBXNativeTarget", "name": "Autoupdate"},
            "cli": {"isa": "PBXNativeTarget", "name": "generate_appcast", "packageProductDependencies": ["product"]},
            "remote": {"isa": "XCRemoteSwiftPackageReference"},
            "product": {"isa": "XCSwiftPackageProductDependency"},
            "build": {"isa": "PBXBuildFile", "productRef": "product"},
            "phase": {"isa": "PBXFrameworksBuildPhase", "files": ["build", "framework"]},
            "framework": {"isa": "PBXBuildFile", "fileRef": "Cocoa"},
        }}

    def test_unused_cli_packages_do_not_force_network_or_manifest_execution(self):
        project = self.project()
        build.framework_only_project(project)
        objects = project["objects"]
        self.assertEqual(objects["root"]["packageReferences"], [])
        self.assertEqual(objects["cli"]["packageProductDependencies"], [])
        self.assertEqual(objects["phase"]["files"], ["framework"])
        self.assertNotIn("remote", objects)
        self.assertNotIn("product", objects)
        self.assertNotIn("build", objects)
        self.assertEqual(objects["sparkle"]["dependencies"], ["dependency"])

    def test_required_framework_package_dependency_is_never_removed(self):
        project = self.project()
        project["objects"]["installer"]["packageProductDependencies"] = ["product"]
        before = json.dumps(project)
        with self.assertRaisesRegex(ValueError, "Autoupdate"):
            build.framework_only_project(project)
        self.assertEqual(json.dumps(project), before)


class MigrationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        spec = importlib.util.spec_from_file_location("migration", Path(__file__).with_name("migration.py"))
        cls.migration = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cls.migration)

    def test_framework_only_success_does_not_satisfy_production_gate(self):
        evidence = {"client_framework": "2.10.1", "installed_framework": "2.10.1", "installed_version": "101", "installer_started": True}
        self.assertTrue(self.migration.transition_failures("sparkle2-to-sparkle2-eddsa", evidence))
        self.assertEqual(self.migration.COVERAGE, "deploy versions and sign_update output installed by the production adapter")

    def test_modern_transition_requires_deploy_and_production_evidence(self):
        evidence = {"client_framework": "2.10.1", "installed_framework": "2.10.1", "installed_version": "101", "installer_started": True}
        self.assertTrue(self.migration.transition_failures("sparkle2-to-sparkle2-eddsa", evidence))

    def test_old_client_must_load_legacy_and_install_sparkle2(self):
        evidence = {"client_framework": "1.21.0", "installed_framework": "2.10.1", "installed_version": "101", "installer_started": True}
        self.assertEqual(self.migration.transition_failures("old121-to-sparkle2-dsa", evidence), [])
        evidence["client_framework"] = "2.10.1"
        self.assertTrue(self.migration.transition_failures("old121-to-sparkle2-dsa", evidence))

    def test_version_plist_alone_cannot_prove_installation(self):
        evidence = {"client_framework": "2.10.1", "installed_framework": "2.10.1", "installed_version": "101"}
        self.assertTrue(self.migration.transition_failures("sparkle2-to-sparkle2-eddsa", evidence))

    def test_old_installed_framework_or_version_fails_transition(self):
        evidence = {"client_framework": "2.10.1", "installed_framework": "2.10.1", "installed_version": "101", "installer_started": True}
        for key, value in [("installed_framework", "1.21.0"), ("installed_version", "100")]:
            with self.subTest(key=key):
                self.assertTrue(self.migration.transition_failures("sparkle2-to-sparkle2-eddsa", dict(evidence, **{key: value})))

    def test_only_declared_transition_names_are_accepted(self):
        with self.assertRaises(ValueError):
            self.migration.transition_failures("unimplemented", {})

    def test_feed_uses_both_archive_signatures(self):
        feed = self.migration.feed_bytes("file:///private/tmp/tg-updater/update.zip", 12, "legacy", "modern")
        self.assertIn(b'sparkle:dsaSignature="legacy"', feed)
        self.assertIn(b'sparkle:edSignature="modern"', feed)
        self.assertIn(b'sparkle:version="101"', feed)

    def test_modern_feed_advertises_https_and_legacy_keeps_local_dsa_transport(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            installed = False
            signed_feeds = []

            def make_app(path, version, *args):
                nonlocal installed
                if version == "100":
                    installed = False
                path.mkdir(parents=True)
                return path

            def command(arguments, **kwargs):
                nonlocal installed
                arguments = list(map(str, arguments))
                stdout = b"signature"
                if arguments[-1] == "--temporary-root":
                    stdout = str(root)
                elif arguments[0] == "ditto":
                    Path(arguments[-1]).write_bytes(b"archive fixture")
                elif "sign-feed" in arguments:
                    signed_feeds.append(Path(arguments[2]).read_bytes())
                elif arguments[0].endswith("Contents/MacOS/UpdLab"):
                    runtime = "1.21.0" if self.migration.SCENARIOS[0] in arguments[0] else "2.10.1"
                    stdout = json.dumps({"version": "101" if installed else "100", "framework": "2.10.1" if installed else runtime}).encode()
                elif kwargs.get("text"):
                    stdout = "signature"
                return SimpleNamespace(stdout=stdout)

            def measured_run(arguments, environment, output, **options):
                nonlocal installed
                legacy = self.migration.SCENARIOS[0] in environment["TG_UPDATE_ARCH_LAB_HOST"]
                runtime = "1.21.0" if legacy else "2.10.1"
                feed = Path(urlparse(environment["TG_UPDATE_ARCH_LAB_FEED"]).path)
                self.assertEqual(signed_feeds[-1], feed.read_bytes())
                enclosure = XML.fromstring(feed.read_bytes()).find("channel/item/enclosure")
                url = urlparse(enclosure.attrib["url"])
                self.assertEqual(url.scheme, "file" if legacy else "https")
                if legacy:
                    self.assertEqual(Path(url.path).read_bytes(), b"archive fixture")
                else:
                    self.assertEqual(url.hostname, "update-lab.invalid")
                    archive = Path(environment["TG_UPDATE_ARCH_LAB_ARCHIVE"])
                    self.assertTrue(archive.is_relative_to(root / "tg-updater"))
                    self.assertEqual(archive.read_bytes(), b"archive fixture")
                self.assertEqual(enclosure.attrib["{http://www.andymatuschak.org/xml-namespaces/sparkle}dsaSignature"], "c2lnbmF0dXJl")
                self.assertEqual(enclosure.attrib["{http://www.andymatuschak.org/xml-namespaces/sparkle}edSignature"], "signature")
                Path(environment["TG_UPDATE_ARCH_LAB"]).write_text("runtime " + runtime + ("\ninstalling\n" if legacy else "\nadapter production\ninstaller-started\n"))
                self.assertIn("complete", options)
                self.assertFalse(options["complete"]())
                installed = True
                self.assertTrue(options["complete"]())
                options["metrics"].update(scope="process-tree-through-completion", completed=True)
                return 0, 0.1, 1024, False

            lab = SimpleNamespace(command=command, measured_run=measured_run, running_target=lambda *args: nullcontext())
            def generate(output, feed, archive, target, key, dsa_key):
                feed.write_bytes(self.migration.feed_bytes("https://update-lab.invalid/beta/update.zip", archive.stat().st_size, "c2lnbmF0dXJl", "signature"))
                signed_feeds.append(feed.read_bytes())
            with patch.object(self.migration, "make_app", side_effect=make_app), patch.object(self.migration, "generate", side_effect=generate):
                results = self.migration.run(root / "runs", root / "fixtures", {"legacy": root, "modern": root}, root / "legacy", root / "modern", "unused", lab)
            self.assertEqual(len(results), 2)
            self.assertTrue(all(row["passed"] for row in results))
            self.assertTrue(all(row["measurement"]["completed"] for row in results))


if __name__ == "__main__":
    unittest.main()
