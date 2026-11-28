import os
import json
import plistlib
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).with_name("signed-run.sh")


class SignedRunTests(unittest.TestCase):
    def test_review_regressions_gate_the_signed_run(self):
        source = SCRIPT.read_text()
        for name in ['test_client_open.py', 'test_recovery_close.py', 'test_surface_pressure.py', 'test_error_diagnostics.py', 'test_watchdog_quarantine.py']:
            self.assertIn('"$lab_dir/' + name + '"', source)
            self.assertLess(source.index('"$lab_dir/' + name + '"'), source.index('swift build --build-system'))

    def test_production_prerequisites_are_checked_before_expensive_work(self):
        source = SCRIPT.read_text()
        self.assertLess(source.index('run_production_scenarios.py" --preflight'), source.index('swift build --build-system'))
        self.assertIn('"$repo_dir/tools/tests/media-production/test_chunk_reader.py"', source)

    def test_production_renderer_is_built_after_codec_preparation(self):
        source = SCRIPT.read_text()
        self.assertLess(source.index('"$lab_dir/prepare_codecs.py"'), source.index('"$lab_dir/test_renderer.py"'))

    def test_shared_codec_selection_is_checked_after_codec_preparation(self):
        source = SCRIPT.read_text()
        self.assertLess(source.index('"$lab_dir/prepare_codecs.py"'), source.index('"$lab_dir/test_app_av1.py"'))

    def test_signed_run_enforces_phase_one_scope_before_building(self):
        self.assertIn('"$repo_dir/tools/tests/media-production/test_phase1_scope.py"', SCRIPT.read_text())

    def test_signed_run_cannot_inherit_an_unsigned_native_decoder_skip(self):
        source = SCRIPT.read_text()
        self.assertIn('export MEDIA_BACKEND_SKIP_SURFACE_TESTS=0', source)

    def test_service_launches_the_production_entry_without_the_baseline(self):
        root = SCRIPT.resolve().parents[3]
        with tempfile.TemporaryDirectory(prefix='media-runner-manifest-') as directory:
            environment = dict(os.environ, CLANG_MODULE_CACHE_PATH=directory, SWIFTPM_MODULECACHE_OVERRIDE=directory)
            manifest = subprocess.run(['swift', 'package', '--package-path', str(root / 'packages/MediaDecodeXPC'), '--disable-sandbox', 'dump-package'], env=environment, capture_output=True, text=True)
        self.assertEqual(manifest.returncode, 0, manifest.stderr)
        targets = {target['name']: target for target in json.loads(manifest.stdout)['targets']}
        self.assertIn('MediaDecodeServiceRunner', targets, 'Cold startup must launch the production service, not the AppKit lab and beta decoder')
        target = targets['MediaDecodeServiceRunner']
        self.assertEqual(target['dependencies'], [{'byName': ['MediaDecodeServer', None]}])
        source = root / 'packages/MediaDecodeXPC/Sources/MediaDecodeServiceRunner/main.swift'
        self.assertEqual(source.read_bytes(), (root / 'Telegram-Mac/MediaDecodeService/main.swift').read_bytes())
        self.assertIn('cp "$binary_dir/MediaDecodeServiceRunner" "$service/Contents/MacOS/MediaDecodeService"', SCRIPT.read_text())
        self.assertIn('MEDIA_BACKEND_SKIP_SURFACE_TESTS=0 python3 "$lab_dir/run_audio_parity.py"', SCRIPT.read_text())

    def test_fault_helper_is_separate_and_has_the_same_sandbox(self):
        source = SCRIPT.read_text()
        self.assertIn('unset MEDIA_LAB_FAULT_INJECTION', source)
        self.assertIn('MEDIA_LAB_FAULT_INJECTION=1 swift build', source)
        self.assertIn('fault_service="$app/Contents/XPCServices/MediaDecodeFaultService.xpc"', source)
        self.assertIn('helper["CFBundleIdentifier"] = "org.telegram.MediaDecodeLab.FaultService"', source)
        signing = next(line for line in source.splitlines() if line.startswith('codesign --force') and '"$fault_service"' in line)
        self.assertIn('MediaDecodeService.entitlements', signing)
        self.assertIn('verify_entitlements.py" "$output_dir/fault-service-entitlements.plist"', source)

    def test_native_fault_compilation_requires_explicit_opt_in(self):
        root = SCRIPT.resolve().parents[3]
        manifest = (root / 'packages/MediaDecodeXPC/Package.swift').read_text()
        self.assertIn('environment["MEDIA_LAB_FAULT_INJECTION"] == "1"', manifest)
        native = (root / 'packages/MediaDecodeXPC/Sources/MediaDecodeFFmpeg/MediaDecodeFFmpeg.c').read_text()
        fault = native.index('*(volatile uint8_t *)(uintptr_t)1 = 0')
        self.assertGreater(native.rfind('#if defined(MEDIA_DECODE_LAB_FAULTS)', 0, fault), native.rfind('#endif', 0, fault))

    def run_script(self, args, identity=None):
        environment = dict(os.environ)
        environment.pop("IMAGE_LAB_SIGN_IDENTITY", None)
        if identity is not None:
            environment["IMAGE_LAB_SIGN_IDENTITY"] = identity
        return subprocess.run(["bash", str(SCRIPT), *args], env=environment, capture_output=True, text=True)

    def test_codec_rebuild_precedes_package_build(self):
        lines = SCRIPT.read_text().splitlines()
        prepare = next(index for index, line in enumerate(lines) if '"$lab_dir/prepare_codecs.py"' in line)
        build = next(index for index, line in enumerate(lines) if line.startswith("swift build"))
        self.assertLess(prepare, build)

    def test_entitlement_extraction_emits_parseable_plist(self):
        command = next(line for line in SCRIPT.read_text().splitlines() if line.startswith("codesign --display --entitlements"))
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory)
            fake = output / "codesign"
            payload = plistlib.dumps({"com.apple.security.app-sandbox": True}).decode()
            fake.write_text("#!/usr/bin/env python3\nimport sys\nprint(" + repr(payload) + " if '--xml' in sys.argv else '[Dict] [Key] com.apple.security.app-sandbox [Value] true')\n")
            fake.chmod(0o755)
            environment = dict(os.environ, PATH=directory + os.pathsep + os.environ["PATH"], output_dir=directory, service="service.xpc")
            result = subprocess.run(["bash", "-c", command], env=environment, capture_output=True)
            self.assertEqual(result.returncode, 0)
            self.assertEqual(plistlib.loads((output / "service-entitlements.plist").read_bytes()), {"com.apple.security.app-sandbox": True})

    def test_requires_one_argument(self):
        result = self.run_script([])
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Usage:", result.stderr)

    def test_rejects_extra_arguments(self):
        result = self.run_script(["one", "two"])
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Usage:", result.stderr)

    def test_requires_driver_identity(self):
        with tempfile.TemporaryDirectory() as output:
            result = self.run_script([output])
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("IMAGE_LAB_SIGN_IDENTITY", result.stderr)

    def test_rejects_ad_hoc_signing(self):
        with tempfile.TemporaryDirectory() as output:
            result = self.run_script([output], identity="-")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("ad-hoc", result.stderr)


if __name__ == "__main__":
    unittest.main()
