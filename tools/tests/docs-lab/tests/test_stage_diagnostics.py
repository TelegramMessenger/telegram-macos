from pathlib import Path
import importlib.util
import json
import os
import shlex
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class StageDiagnosticsTests(unittest.TestCase):
    def test_stage_program_is_separate_from_acceptance_host(self):
        with tempfile.TemporaryDirectory() as output:
            subprocess.run([sys.executable, str(ROOT / 'prepare.py'), output], check=True)
            package = Path(output) / 'lab-package'
            manifest = (package / 'Package.swift').read_text()
            self.assertIn('.executableTarget(name: "DocsLabStages"', manifest)
            host_target = manifest[manifest.index('.executableTarget(name: "DocsLab",'):manifest.index('.executableTarget(name: "DocsLabStages"')]
            self.assertNotIn('DocumentServer', host_target)
            stage = (package / 'Sources/DocsLabStages/main.swift').read_text()
            self.assertIn('DocumentParser.renderNaturalReply(', stage)
            self.assertIn('DocumentParser.renderPDFNatural(', stage)
            self.assertIn('DocumentNaturalWire.decode(', stage)
            self.assertIn('"excludes_xpc_and_startup": true', stage)
            self.assertIn('stages.json', stage)
            self.assertNotIn('metrics.json', stage)

    def test_first_measured_sample_is_not_labelled_cold(self):
        stage = (ROOT / 'Sources/DocsLabStages/main.swift').read_text()
        self.assertIn('"first_measured_ns": firstMeasured', stage)
        self.assertNotIn('"cold_ns"', stage)

    def test_native_and_target_raster_formats_explain_raw_copy_eligibility(self):
        stage = (ROOT / 'Sources/DocsLabStages/main.swift').read_text()
        self.assertIn('func rasterFormats(_ native: CGImage)', stage)
        helpers = stage[stage.index('func rasterFormat('):stage.index('func measure(')]
        with tempfile.TemporaryDirectory() as directory:
            directory = Path(directory)
            source = directory / 'main.swift'
            source.write_text('import AppKit\n' + helpers + '''
func raster(_ space: CGColorSpace, _ row: Int) -> CGImage {
    let context = CGContext(data: nil, width: 3, height: 2, bitsPerComponent: 8, bytesPerRow: row, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    return context.makeImage()!
}
let eligible = rasterFormats(raster(CGColorSpace(name: CGColorSpace.sRGB)!, 64))
let conversion = rasterFormats(raster(CGColorSpaceCreateDeviceRGB(), 12))
precondition(eligible["raw_copy_eligible"] as? Bool == true)
precondition(conversion["raw_copy_eligible"] as? Bool == false)
for record in [eligible, conversion] {
    for field in ["native_source", "binary_target"] {
        let format = record[field] as! [String: Any]
        precondition(format["width"] as? Int == 3)
        precondition(format["height"] as? Int == 2)
        precondition(format["bytes_per_row"] as? Int != nil)
        precondition(format["bitmap_info"] as? UInt32 != nil)
        precondition(format["bits_per_component"] as? Int == 8)
        precondition(format["bits_per_pixel"] as? Int == 32)
        precondition(format["color_space"] as? String != nil)
    }
}
precondition((eligible["native_source"] as! [String: Any])["bytes_per_row"] as? Int == 64)
precondition((eligible["binary_target"] as! [String: Any])["bytes_per_row"] as? Int == 12)
print("raster format diagnostics passed")
''')
            env = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(directory / 'cache'))
            subprocess.run(['swiftc', str(source), '-o', str(directory / 'probe')], env=env, check=True)
            result = subprocess.run([str(directory / 'probe')], capture_output=True, text=True, check=True)
            self.assertIn('raster format diagnostics passed', result.stdout)
        self.assertIn('"raster_formats": rasterFormats(expected!)', stage)
        metadata = stage.index('"raster_formats": rasterFormats(expected!)')
        self.assertGreater(metadata, stage.index('for index in 0 ..< 33'))
        host = (ROOT / 'Sources/DocsLab/main.swift').read_text()
        budget = (ROOT / 'budget.py').read_text()
        self.assertNotIn('rasterFormats', host)
        self.assertNotIn('raster_formats', budget)

    def test_diagnostic_failure_is_informational_and_still_enforces_budget_report(self):
        runner = (ROOT / 'signed-run.sh').read_text()
        acceptance = runner.index('if "$lab_app/Contents/MacOS/DocsLab"')
        tail = runner[runner.index('\nfi\n', acceptance) + 4:]
        spec = importlib.util.spec_from_file_location('stage_test_budget', ROOT / 'budget.py')
        budget = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(budget)
        for stage_status, budget_failure in [(0, False), (7, False), (0, True), (7, True)]:
            with self.subTest(stage_status=stage_status, budget_failure=budget_failure), tempfile.TemporaryDirectory() as directory:
                output = Path(directory)
                app = output / 'DocsLab.app'
                binary = app / 'Contents/MacOS/DocsLabStages'
                binary.parent.mkdir(parents=True)
                binary.write_text('#!/bin/sh\necho stage-diagnostic-output\nexit "$DOCS_TEST_STAGE_EXIT"\n')
                binary.chmod(0o755)
                report = {
                    'baseline_revision': '8c4109ea0',
                    'sandbox_verified': True,
                    'recovery_verified': True,
                    'native_during_ocr_verified': True,
                    'rich_text_during_ocr_verified': True,
                    'cases': [
                        {'name': name, 'baseline_ns': [100] * 30, 'isolated_ns': [111 if budget_failure else 109] * 30, 'cold_baseline_ns': 100, 'cold_isolated_ns': 109, 'prewarm_verified': True, 'first_after_prewarm_baseline_ns': 100, 'first_after_prewarm_isolated_ns': 109, 'parity': True}
                        for name in budget.REQUIRED_CASES
                    ],
                }
                (output / 'metrics.json').write_text(json.dumps(report))
                script = 'set -euo pipefail\n' + '\n'.join([
                    'lab_root=' + shlex.quote(str(ROOT)),
                    'lab_output=' + shlex.quote(str(output)),
                    'lab_app=' + shlex.quote(str(app)),
                ]) + '\n' + tail
                result = subprocess.run(['bash', '-c', script], capture_output=True, text=True, env=dict(os.environ, DOCS_TEST_STAGE_EXIT=str(stage_status)))
                self.assertTrue((output / 'budget.json').exists())
                evaluated = json.loads((output / 'budget.json').read_text())
                self.assertEqual(bool(evaluated['failures']), budget_failure)
                self.assertEqual(result.returncode == 0, not budget_failure)
                if stage_status:
                    self.assertIn('stage-diagnostic-output', result.stderr)

    def test_runner_runs_signed_diagnostics_after_acceptance_measurements(self):
        runner = (ROOT / 'signed-run.sh').read_text()
        self.assertIn('cp "$lab_binary/DocsLabStages" "$lab_app/Contents/MacOS/DocsLabStages"', runner)
        signing = runner.index('codesign --force --sign "$IMAGE_LAB_SIGN_IDENTITY" "$lab_app/Contents/MacOS/DocsLabStages"')
        verify = runner.index('codesign --verify --deep --strict "$lab_app"')
        acceptance = runner.index('if "$lab_app/Contents/MacOS/DocsLab"')
        diagnostic = runner.index('"$lab_app/Contents/MacOS/DocsLabStages" "$lab_output"')
        budget = runner.index('python3 "$lab_root/budget.py"')
        self.assertLess(signing, verify)
        self.assertLess(acceptance, diagnostic)
        self.assertLess(diagnostic, budget)
        self.assertIn('"$lab_output/stages.json"', runner)


if __name__ == '__main__':
    unittest.main()
