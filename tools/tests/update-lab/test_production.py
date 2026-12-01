from pathlib import Path
import importlib.util
import plistlib
import subprocess
import unittest


ROOT = Path(__file__).resolve().parents[3]
ADAPTERS = {
    "Sparkle": {"SPUDownloadDriver.m", "SPUDownloader.m", "SPUUpdater.m", "SPUInstallerDriver.m", "SUInstallerLauncher.m"},
    "Autoupdate": {"AppInstaller.m", "SUPlainInstaller.m", "AgentConnection.m", "AutoupdateMain.m"},
    "Installer Progress": {"InstallerProgressAppController.m", "InstallerAgentMain.m"},
}


class ProductionTests(unittest.TestCase):
    def test_production_compile_sources_use_generated_adapters(self):
        spec = importlib.util.spec_from_file_location("sparkle_project", ROOT / "buildbox/sparkle2/project.py")
        generator = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(generator)
        checked_in = plistlib.loads((ROOT / "core-xprojects/Sparkle2/Sparkle.xcodeproj/project.pbxproj").read_bytes())
        for label, project in (("checked in", checked_in), ("regenerated", generator.make_project())):
            objects = project["objects"]
            for name, expected in ADAPTERS.items():
                target = next(value for value in objects.values() if value.get("isa") == "PBXNativeTarget" and value.get("name") == name)
                references = [objects[objects[key]["fileRef"]] for phase in target["buildPhases"] if objects[phase]["isa"] == "PBXSourcesBuildPhase" for key in objects[phase]["files"]]
                for filename in expected:
                    with self.subTest(project=label, target=name, source=filename):
                        matches = [reference for reference in references if Path(reference.get("path", "")).name == filename]
                        self.assertEqual(len(matches), 1)
                        self.assertEqual((matches[0]["sourceTree"], matches[0]["path"]), ("DERIVED_FILE_DIR", filename))
                        producers = [objects[phase] for phase in target["buildPhases"] if "$(DERIVED_FILE_DIR)/" + filename in objects[phase].get("outputPaths", [])]
                        self.assertEqual(len(producers), 1)
                        self.assertLess(target["buildPhases"].index(next(key for key in target["buildPhases"] if objects[key] is producers[0])), target["buildPhases"].index(next(key for key in target["buildPhases"] if objects[key]["isa"] == "PBXSourcesBuildPhase")))

    def test_framework_build_omits_xpc_targets(self):
        project = plistlib.loads((ROOT / "core-xprojects/Sparkle2/Sparkle.xcodeproj/project.pbxproj").read_bytes())
        objects = project["objects"]
        framework = next(value for value in objects.values() if value.get("isa") == "PBXNativeTarget" and value.get("name") == "Sparkle")
        dependencies = {objects[objects[key]["target"]]["name"] for key in framework["dependencies"]}
        self.assertEqual(dependencies, {"Autoupdate", "Installer Progress"})
        self.assertFalse(any("XPCServices" in objects[key].get("dstPath", "") for key in framework["buildPhases"]))

    def test_framework_revision_is_the_telegram_sparkle2_fork(self):
        revision = subprocess.check_output(["git", "rev-parse", "HEAD:submodules/Sparkle"], cwd=ROOT, text=True).strip()
        self.assertEqual(revision, "29f66d76d6ee73a33f61c9012717afa926b3cd4a")

    def test_signed_run_typechecks_production_consumers(self):
        self.assertIn('"test_consumers"', (ROOT / "tools/tests/update-lab/lab.py").read_text())

    def test_embed_phase_requires_modern_helpers(self):
        project = (ROOT / "Telegram.xcodeproj/project.pbxproj").read_text()
        self.assertIn("buildbox/embed-sparkle2.sh", project)
        self.assertIn("Sparkle 2", (ROOT / "Telegram-Mac.xcworkspace/contents.xcworkspacedata").read_text())

    def test_production_uses_the_modern_driver(self):
        source = (ROOT / "Telegram-Mac/updater/AppUpdateViewController.swift").read_text()
        for legacy in ("SUBasicUpdateDriver", "SUUpdaterPrivate", "SUUpdaterDelegate", "SPUURLRequest"):
            self.assertNotIn(legacy, source)
        self.assertIn("SPUUpdater(hostBundle:", source)
        self.assertIn("SPUUserDriver", source)
        self.assertIn("bestValidUpdate(in", source)

    def test_installer_uses_the_telegram_extractor(self):
        adapter = ROOT / "buildbox/sparkle2/prepare.py"
        self.assertTrue(adapter.exists())
        source = adapter.read_text()
        self.assertIn("TGExtractUpdate", (ROOT / "buildbox/sparkle2/Unarchiver.m.inc").read_text())
        self.assertIn("UpdateArchive", source)


if __name__ == "__main__":
    unittest.main()
