import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from build import ROOT, UPDATER, extract, channel_fixture, framework_path


class ArchiveHandoffTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.build = tempfile.TemporaryDirectory(prefix="archive-handoff-")
        cls.addClassCleanup(cls.build.cleanup)
        folder = Path(cls.build.name)
        framework = framework_path()
        source = Path(os.environ.get("UPDATE_LAB_SOURCE", ROOT / UPDATER)).read_text()
        main = folder / "main.swift"
        fixture = channel_fixture(source).replace("next(.finished(archive.path))", 'next(.finished(archive.path)); if CommandLine.arguments[1] == "late-progress" { next(.progress(1, size)) }; channelFinishHook?()')
        main.write_text(extract(source) + "\n" + fixture + "\n" + Path(__file__).with_name("ArchiveHandoffMain.swift").read_text())
        cls.binary = folder / "handoff"
        result = subprocess.run(["xcrun", "swiftc", "-D", "DEBUG", "-O", "-module-cache-path", str(folder / "modules"), "-F", str(framework.parent), "-framework", "Sparkle", "-Xlinker", "-rpath", "-Xlinker", str(framework.parent), str(Path(__file__).with_name("Stubs.swift")), str(main), "-o", str(cls.binary)], capture_output=True, text=True)
        if result.returncode:
            raise AssertionError(result.stdout + result.stderr)

    def invoke(self, mode):
        with tempfile.TemporaryDirectory(prefix="handoff-fixture-") as directory:
            root = Path(directory)
            archive = root / "source"
            archive.write_bytes(b"channel archive")
            result = subprocess.run([str(self.binary), mode, directory], env=dict(os.environ, TG_UPDATE_ARCH_LAB_CHANNEL_ARCHIVE=str(archive), TG_UPDATE_ARCH_LAB_CHANNEL_EXPORT_ROOT=str(root / "exports")), capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(archive.read_bytes(), b"channel archive")

    def test_channel_export_is_consumed(self):
        self.invoke("export")

    def test_failed_storage_removes_channel_export(self):
        self.invoke("store-failure")

    def test_cancel_cleans_adapter_without_deinit(self):
        self.invoke("abort")

    def test_failure_cleans_adapter_without_deinit(self):
        self.invoke("failure")

    def test_extraction_cleans_adapter_without_deinit(self):
        self.invoke("extract")

    def test_termination_cleans_adapter_without_deinit(self):
        self.invoke("termination")

    def test_channel_progress_does_not_restart_for_local_transfer(self):
        self.invoke("progress")

    def test_cancelled_queued_export_is_removed_without_completion(self):
        self.invoke("queued-abort")

    def test_termination_removes_queued_export_before_main_delivery(self):
        self.invoke("queued-termination")

    def test_fixture_archive_is_copied_without_taking_ownership(self):
        self.invoke("borrowed")

    def test_late_channel_progress_cannot_overwrite_completed_download(self):
        self.invoke("late-progress")

    def test_http_download_still_publishes_progress(self):
        self.invoke("http-progress")
