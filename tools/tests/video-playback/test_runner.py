import importlib.util
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).with_name("run.py")
spec = importlib.util.spec_from_file_location("video_playback_runner", SCRIPT)
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)


class PlaybackRunnerTests(unittest.TestCase):
    def test_production_decoder_can_find_an_embedded_xpc_helper(self):
        source = SCRIPT.read_text()
        self.assertIn("VideoPlaybackTests.app", source)
        self.assertIn("XPCServices", source)
        self.assertIn("MediaDecodeService.xpc", source)

    def test_only_driver_identity_may_sign_the_new_host(self):
        source = SCRIPT.read_text()
        self.assertIn("IMAGE_LAB_SIGN_IDENTITY", source)
        self.assertIn("codesign", source)

    def test_missing_or_ad_hoc_identity_is_rejected(self):
        for environment in ({}, {"IMAGE_LAB_SIGN_IDENTITY": "-"}, {"IMAGE_LAB_SIGN_IDENTITY": "  "}):
            with self.assertRaises(SystemExit):
                runner.signing_identity(environment)
        self.assertEqual(runner.signing_identity({"IMAGE_LAB_SIGN_IDENTITY": "Driver Certificate"}), "Driver Certificate")

    def test_bundle_preserves_existing_helper_and_signs_only_host(self):
        calls = []
        def run(command, **kwargs):
            calls.append(command)
            return subprocess.CompletedProcess(command, 0)
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            helper = root / "existing/MediaDecodeService.xpc"
            resource = helper / "Contents/_CodeSignature/CodeResources"
            resource.parent.mkdir(parents=True)
            resource.write_bytes(b"existing signature")
            bundle, executable = runner.prepare_test_bundle(root / "output", helper, run=run)
            copied = bundle / "Contents/XPCServices/MediaDecodeService.xpc/Contents/_CodeSignature/CodeResources"
            self.assertEqual(copied.read_bytes(), resource.read_bytes())
            self.assertEqual(executable, bundle / "Contents/MacOS/VideoPlaybackTests")
            self.assertEqual(plistlib.loads((bundle / "Contents/Info.plist").read_bytes())["CFBundleExecutable"], executable.name)
            runner.sign_test_bundle(bundle, "Driver Certificate", run=run)
        signed = [command for command in calls if "--sign" in command]
        self.assertEqual(len(signed), 1)
        self.assertEqual(signed[0][-1], str(bundle))
        self.assertNotIn("--deep", signed[0])
        self.assertEqual(calls[-1], ["codesign", "--verify", "--deep", "--strict", str(bundle)])

    def test_missing_helper_never_runs_signing(self):
        calls = []
        with tempfile.TemporaryDirectory() as directory:
            with self.assertRaises(SystemExit):
                runner.prepare_test_bundle(Path(directory), Path(directory) / "missing", run=lambda *args, **kwargs: calls.append(args))
        self.assertEqual(calls, [])


if __name__ == "__main__":
    unittest.main()
