import importlib.util
from pathlib import Path
import subprocess
import tempfile
import unittest

import build
import lab


ROOT = build.ROOT


def adapter():
    spec = importlib.util.spec_from_file_location("sparkle_adapter", ROOT / "buildbox/sparkle2/prepare.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class ReviewRegressions(unittest.TestCase):
    def test_attempts_use_separate_installer_services(self):
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary)
            adapter().prepare(output)
            for name in ("SPUUpdater.m", "SPUInstallerDriver.m", "SUInstallerLauncher.m"):
                self.assertIn("TGInstallationIdentifier", (output / name).read_text())
            installer = (output / "AppInstaller.m").read_text()
            self.assertIn("TGOriginalBundleIdentifier", installer)
            self.assertIn("_telegramInstallRequested", installer)

    def test_disconnected_uncommitted_installer_is_cleaned_up(self):
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary)
            adapter().prepare(output)
            self.assertIn("strongSelf->_activeConnection != nil && !strongSelf->_telegramInstallRequested", (output / "AppInstaller.m").read_text())

    def test_staging_preserves_the_ready_reply(self):
        source = (ROOT / build.UPDATER).read_text()
        driver = build.declaration(source, r"^private class ExternalUpdateDriver:")
        self.assertNotIn("suspendReadyUpdate", driver)
        self.assertNotIn("restoreReadyUpdate", driver)

    def test_quit_uses_relaunch_choice_without_installation_veto(self):
        source = (ROOT / build.UPDATER).read_text()
        self.assertNotIn("func updaterShouldRelaunchApplication", source)
        self.assertIn("setRelaunch", source)
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary)
            adapter().prepare(output)
            self.assertIn("TGInstallationRelaunch", (output / "SPUInstallerDriver.m").read_text())

    def test_download_name_is_selected_from_item_url(self):
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary)
            adapter().prepare(output)
            source = (output / "SPUDownloadDriver.m").read_text()
            self.assertIn("_updateItem.fileURL.lastPathComponent", source)
            source = (output / "SPUDownloader.m").read_text()
            self.assertNotIn("_sessionTask.response.suggestedFilename", source)

    def test_production_harness_supports_migration_temporary_root(self):
        main = (build.HERE / "main.swift").read_text()
        self.assertIn('"--temporary-root"', main)
        self.assertLess(main.index('"--temporary-root"'), main.index("UpdateArchitectureLab.runIfRequested"))

    def test_lifecycle_requires_a_live_target_and_ready_controls(self):
        for name in ("staged-refresh", "ready-tamper", "install-on-quit", "relaunch"):
            with self.subTest(name=name):
                self.assertTrue(lab.lifecycle_failures(name, {"installed_version": "101", "version_before_quit": "100"}, "/app"))

    def test_signed_lab_includes_http_names_and_offline_staging(self):
        for name in ("http-filename-thin", "http-filename-delta", "staged-offline"):
            self.assertIn(name, lab.SCENARIOS)

    def test_feed_rewrite_preserves_eddsa_delta_path(self):
        archive_root = Path("/fixtures/archives")
        data = b'<enclosure arm64Delta0Url="file:///fixtures/archives/ed/arm64.delta" url="file:///fixtures/archives/universal.zip"/>'
        self.assertIn(b'https://update-lab.invalid/ed/arm64.delta', lab.modern_feed_content(data, archive_root))

    def test_local_archive_lookup_preserves_delta_subdirectory(self):
        source = (ROOT / build.UPDATER).read_text()
        driver = build.declaration(source, r"^private class ExternalUpdateDriver:")
        self.assertIn("item.fileURL!.path", driver)
        source = (build.HERE / "lab.py").read_text()
        self.assertNotIn("rb'https://update-lab.invalid/\\1'", source)


if __name__ == "__main__":
    unittest.main()
