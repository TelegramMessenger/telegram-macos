import hashlib
import io
import subprocess
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import opus


class OpusTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.archive = self.folder / "opus-1.6.1.tar.gz"
        with tarfile.open(self.archive, "w:gz") as contents:
            for name in ("include/opus.h", ".libs/libopus.a", "build/opus.lib"):
                member = tarfile.TarInfo(f"opus-1.6.1/{name}")
                member.size = len(name)
                contents.addfile(member, io.BytesIO(name.encode()))
        self.checksum = hashlib.sha256(self.archive.read_bytes()).hexdigest()

    def build(self, system, code=0):
        with patch.object(opus.subprocess, "run") as run:
            run.return_value.returncode = code
            return opus.build(self.archive, self.checksum, self.folder / system, system, 4)

    def test_the_folder_has_what_the_package_looks_for(self):
        manifest = (opus.calls.REPO / "packages/MediaRecorder/Package.swift").read_text()
        self.assertIn(f"/{opus.HEADERS.as_posix()}", manifest)
        self.assertEqual(opus.calls.HEADERS["third_party/opus/src/include"], "opus/include")
        for system, name in {"posix": "libopus.a", "nt": "opus.lib"}.items():
            library = self.build(system)
            self.assertEqual(library, self.folder / system / "lib" / name)
            self.assertTrue(library.is_file())
            self.assertTrue((self.folder / system / opus.HEADERS / "opus.h").is_file())
            self.assertIn(f'"{name}"', manifest)

    def test_every_system_has_the_features_of_the_build_for_macos(self):
        script = opus.calls.PINS["opus"].read_text()
        posix, windows = (" ".join(sum(opus.commands(system, 4), [])) for system in ("posix", "nt"))
        for flag in ("--disable-asm", "--enable-intrinsics", "--enable-dred", "-DNDEBUG", "-DUSE_WEIGHTS_FILE"):
            self.assertIn(flag, script)
            self.assertIn(flag, posix)
        for flag in ("-DOPUS_DRED=ON", "-DNDEBUG", "-DUSE_WEIGHTS_FILE"):
            self.assertIn(flag, windows)

    def test_only_windows_on_arm_takes_neon_for_granted(self):
        def configure(system, machine):
            return " ".join(opus.commands(system, 4, machine)[0])

        for flag in ("-DOPUS_MAY_HAVE_NEON=OFF", "-DOPUS_PRESUME_NEON=ON", "/DOPUS_ARM_MAY_HAVE_NEON_INTR"):
            self.assertIn(flag, configure("nt", "ARM64"))
            self.assertIn(flag, configure("nt", "aarch64"))
            self.assertNotIn(flag, configure("nt", "AMD64"))
            self.assertNotIn(flag, configure("posix", "arm64"))
            self.assertNotIn(flag, configure("posix", "aarch64"))

    def test_invalid_jobs_are_refused_before_creating_the_output(self):
        for jobs in ("0", "-1", "1.5"):
            with self.subTest(jobs=jobs):
                output = self.folder / "result"
                result = subprocess.run([sys.executable, "-B", str(Path(opus.__file__)), str(output), "--jobs", jobs],
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode, 2)
                self.assertIn("positive integer" if jobs in ("0", "-1") else "invalid int value", result.stderr)
                self.assertFalse(output.exists())

    def test_a_failed_build_and_another_archive_stop(self):
        with self.assertRaises(SystemExit):
            self.build("posix", 1)
        self.checksum = "ab12"
        with self.assertRaises(SystemExit):
            self.build("nt")


if __name__ == "__main__":
    unittest.main()
