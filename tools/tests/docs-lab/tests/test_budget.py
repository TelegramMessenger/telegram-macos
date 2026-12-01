import copy
import importlib.util
import json
import math
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class BudgetTests(unittest.TestCase):
    def setUp(self):
        spec = importlib.util.spec_from_file_location("budget", ROOT / "budget.py")
        self.budget = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.budget)
        self.report = {
            "baseline_revision": "8c4109ea0",
            "sandbox_verified": True,
            "recovery_verified": True,
            "native_during_ocr_verified": True,
            "rich_text_during_ocr_verified": True,
            "cases": [
                {"name": name, "baseline_ns": [100] * 30, "isolated_ns": [109] * 30, "cold_baseline_ns": 100, "cold_isolated_ns": 109, "prewarm_verified": True, "first_after_prewarm_baseline_ns": 100, "first_after_prewarm_isolated_ns": 109, "parity": True}
                for name in sorted(self.budget.GATED_CASES) + sorted(self.budget.REQUIRED_CASES - self.budget.GATED_CASES)
            ],
        }

    def check_failure(self):
        self.assertTrue(self.budget.evaluate(self.report)["failures"])

    def test_avatar_file_and_remote_favicon_paths_are_required(self):
        self.assertIn("avatar-pdf-file-paste", self.budget.REQUIRED_CASES)
        self.assertIn("favicon-pdf", self.budget.REQUIRED_CASES)

    def test_review_round_five_ingresses_are_required(self):
        self.assertTrue({"wallet-pdf-icon", "avatar-pdf-file-picker", "svg-chat-paste"}.issubset(self.budget.REQUIRED_CASES))

    def test_mini_app_story_pdf_is_required(self):
        self.assertIn("mini-app-pdf-story", self.budget.REQUIRED_CASES)

    def test_svg_file_preflight_and_valid_avatar_picker_are_required(self):
        self.assertTrue({"svg-file-preview", "avatar-png-file-picker"}.issubset(self.budget.REQUIRED_CASES))

    def test_disguised_sticker_pdf_is_required(self):
        self.assertIn("sticker-disguised-pdf", self.budget.REQUIRED_CASES)

    def test_received_scaled_photo_paths_are_required(self):
        self.assertTrue({"secret-chat-scaled-pdf-photo", "scaled-png-photo"}.issubset(self.budget.REQUIRED_CASES))

    def test_wallpaper_and_large_bitmap_imports_are_required(self):
        self.assertTrue({"wallpaper-disguised-pdf", "avatar-large-png-file-picker"}.issubset(self.budget.REQUIRED_CASES))

    def test_svg_wallpaper_render_and_gift_metadata_are_required(self):
        self.assertTrue({"wallpaper-svg-pattern", "wallpaper-svg-metadata"}.issubset(self.budget.REQUIRED_CASES))

    def test_under_budget_passes(self):
        self.assertEqual(self.budget.evaluate(self.report)["failures"], [])

    def test_large_image_case_is_required(self):
        self.assertIn("vision-text-qr-6k", self.budget.REQUIRED_CASES)

    def test_large_rtfd_attachment_case_is_required(self):
        self.assertIn("rtfd-large-attachment", self.budget.REQUIRED_CASES)

    def test_deferred_rich_text_concurrency_is_informational(self):
        self.report["rich_text_during_ocr_verified"] = False
        self.assertEqual(self.budget.evaluate(self.report)["failures"], [])

    def test_portrait_pdf_case_is_required(self):
        self.assertIn("pdf-portrait-thumbnail", self.budget.REQUIRED_CASES)

    def test_natural_pdf_paste_case_is_required(self):
        self.assertIn("pdf-natural-paste", self.budget.REQUIRED_CASES)

    def test_markdown_pdf_data_image_case_is_required(self):
        self.assertIn("markdown-pdf-data-image", self.budget.REQUIRED_CASES)

    def test_missing_deferred_markdown_pdf_image_is_informational(self):
        self.report["cases"] = [case for case in self.report["cases"] if case["name"] != "markdown-pdf-data-image"]
        self.assertEqual(self.budget.evaluate(self.report)["failures"], [])

    def test_received_markdown_parser_case_is_required(self):
        self.assertIn("markdown-import", self.budget.REQUIRED_CASES)

    def test_disguised_rtfd_preview_case_is_required(self):
        self.assertIn("rtfd-disguised-pdf-preview", self.budget.REQUIRED_CASES)

    def test_svg_import_and_original_rtfd_upload_are_required(self):
        self.assertIn("svg-natural-import", self.budget.REQUIRED_CASES)
        self.assertIn("rtfd-svg-preservation", self.budget.REQUIRED_CASES)

    def test_missing_deferred_markdown_is_informational(self):
        self.report["cases"] = [case for case in self.report["cases"] if case["name"] != "markdown-import"]
        self.assertEqual(self.budget.evaluate(self.report)["failures"], [])

    def test_contact_and_distinct_phone_cases_are_required(self):
        self.assertIn("vcard-parse", self.budget.REQUIRED_CASES)
        self.assertIn("phone-format-distinct", self.budget.REQUIRED_CASES)

    def test_passport_image_case_is_required(self):
        self.assertIn("passport-image", self.budget.REQUIRED_CASES)

    def test_missing_deferred_passport_is_informational(self):
        self.report["cases"] = [case for case in self.report["cases"] if case["name"] != "passport-image"]
        self.assertEqual(self.budget.evaluate(self.report)["failures"], [])

    def test_deferred_passport_regression_is_informational(self):
        case = next((case for case in self.report["cases"] if case["name"] == "passport-image"), None)
        self.assertIsNotNone(case)
        case["isolated_ns"] = [111] * 30
        self.assertEqual(self.budget.evaluate(self.report)["failures"], [])

    def test_deferred_passport_parity_is_informational(self):
        case = next((case for case in self.report["cases"] if case["name"] == "passport-image"), None)
        self.assertIsNotNone(case)
        case["parity"] = False
        self.assertEqual(self.budget.evaluate(self.report)["failures"], [])

    def test_exact_budget_passes(self):
        self.report["cases"][0]["isolated_ns"] = [110] * 30
        self.assertEqual(self.budget.evaluate(self.report)["failures"], [])

    def test_median_regression_fails(self):
        self.report["cases"][0]["isolated_ns"] = [111] * 30
        self.check_failure()

    def test_first_after_prewarm_regression_fails(self):
        self.report["cases"][0]["first_after_prewarm_isolated_ns"] = 111
        self.check_failure()

    def test_missing_first_after_prewarm_measurement_fails(self):
        del self.report["cases"][0]["first_after_prewarm_baseline_ns"]
        self.check_failure()

    def test_tail_regression_fails(self):
        self.report["cases"][0]["isolated_ns"][-3:] = [200] * 3
        self.check_failure()

    def test_empty_results_fail(self):
        self.report["cases"] = []
        self.check_failure()

    def test_missing_case_fails(self):
        self.report["cases"] = [case for case in self.report["cases"] if case["name"] != "received-pdf-preview"]
        self.check_failure()

    def test_duplicate_case_fails(self):
        self.report["cases"].append(copy.deepcopy(self.report["cases"][0]))
        self.check_failure()

    def test_too_few_samples_fail(self):
        self.report["cases"][0]["baseline_ns"] = [100]
        self.check_failure()

    def test_nonfinite_samples_fail(self):
        for value in [math.nan, math.inf, -1, 0, True, "100"]:
            with self.subTest(value=value):
                self.report["cases"][0]["baseline_ns"] = [value] * 30
                self.check_failure()

    def test_parity_failure_fails(self):
        self.report["cases"][0]["parity"] = False
        self.check_failure()

    def test_unverified_sandbox_fails(self):
        self.report["sandbox_verified"] = False
        self.check_failure()

    def test_unverified_recovery_fails(self):
        self.report["recovery_verified"] = False
        self.check_failure()

    def test_deferred_native_concurrency_is_informational(self):
        self.report["native_during_ocr_verified"] = False
        self.assertEqual(self.budget.evaluate(self.report)["failures"], [])

    def test_wrong_baseline_fails(self):
        self.report["baseline_revision"] = "HEAD"
        self.check_failure()

    def test_command_fails_closed_for_malformed_json(self):
        with tempfile.TemporaryDirectory() as output:
            report = Path(output) / "metrics.json"
            report.write_text("{}")
            result = subprocess.run([sys.executable, str(ROOT / "budget.py"), str(report)], capture_output=True)
            self.assertNotEqual(result.returncode, 0)


class RunnerContractTests(unittest.TestCase):
    def test_passport_fixture_model_and_baseline_are_pinned(self):
        with tempfile.TemporaryDirectory() as output:
            subprocess.run([sys.executable, str(ROOT / "prepare.py"), output], check=True)
            output = Path(output)
            fixture = output / "fixtures/passport-specimen.png"
            self.assertEqual(fixture.read_bytes(), (ROOT / "Fixtures/passport-specimen.png").read_bytes())
            self.assertTrue(fixture.read_bytes().startswith(b"\x89PNG\r\n\x1a\n"))
            model = subprocess.check_output(["git", "show", "8c4109ea0:Resources/data/ocr_nn.bin"], cwd=ROOT.parents[2])
            self.assertEqual((output / "fixtures/ocr_nn.bin").read_bytes(), model)
            baseline = (output / "lab-package/Sources/DocsLab/Original.swift").read_text()
            self.assertIn("let string = recognizeMRZ(image, nil, model)", baseline)
            self.assertIn('return TGPassportMRZ.parseLines(string?.components(separatedBy: "\\n"))', baseline)
            self.assertNotIn("DocumentNativeParser", baseline)
            self.assertIn("func originalMarkdownDataImage", baseline)
            self.assertIn("let image = NSImage(data: data)", baseline)
            current = (output / "lab-package/Sources/DocsLab/CurrentMarkdown.swift").read_text()
            self.assertIn("CGImageSourceCreateWithData", current)
            self.assertNotIn("NSImage(data:", current)
            provenance = json.loads((output / "baseline-provenance.json").read_text())
            self.assertIn("packages/PassportUI/Sources/PassportUI/PassportController.swift", provenance["source_sha256"])
            self.assertIn("packages/InstantPageUI/Sources/InstantPageUI/MarkdownInstantPage.swift", provenance["source_sha256"])
            self.assertIn("packages/OCR/Sources/ocr.mm", provenance["source_sha256"])
            self.assertEqual(len(provenance["passport_fixture_sha256"]), 64)
            self.assertEqual(len(provenance["passport_model_sha256"]), 64)

    def test_lab_entitlements_match_production_exactly(self):
        production = ROOT.parents[2] / "Telegram-Mac/DocumentService/DocumentService.entitlements"
        with production.open("rb") as stream:
            expected = plistlib.load(stream)
        with (ROOT / "service.entitlements").open("rb") as stream:
            actual = plistlib.load(stream)
        self.assertEqual(actual, expected)
        self.assertEqual(actual, {"com.apple.security.app-sandbox": True})

    def test_lab_service_preserves_production_info_template(self):
        production = ROOT.parents[2] / "Telegram-Mac/DocumentService/Info.plist"
        with production.open("rb") as stream:
            expected = plistlib.load(stream)
        replacements = {
            "$(EXECUTABLE_NAME)": "DocumentService",
            "$(PRODUCT_BUNDLE_IDENTIFIER)": "org.telegram.docs-lab.DocumentService",
            "$(PRODUCT_NAME)": "DocumentService",
            "$(MACOSX_DEPLOYMENT_TARGET)": "10.15",
        }
        expected = {key: replacements.get(value, value) if isinstance(value, str) else value for key, value in expected.items()}
        with tempfile.TemporaryDirectory() as output:
            app = Path(output) / "DocsLab.app"
            service = app / "Contents/XPCServices/DocumentService.xpc/Contents"
            service.mkdir(parents=True)
            subprocess.run([sys.executable, str(ROOT / "bundle.py"), str(app)], check=True)
            with (service / "Info.plist").open("rb") as stream:
                actual = plistlib.load(stream)
        self.assertEqual(actual, expected)

    def test_lab_has_separate_fast_service_bundle(self):
        with tempfile.TemporaryDirectory() as output:
            app = Path(output) / "DocsLab.app"
            for name in ["DocumentService", "DocumentFastService"]:
                (app / f"Contents/XPCServices/{name}.xpc/Contents").mkdir(parents=True)
            subprocess.run([sys.executable, str(ROOT / "bundle.py"), str(app)], check=True)
            with (app / "Contents/XPCServices/DocumentFastService.xpc/Contents/Info.plist").open("rb") as stream:
                actual = plistlib.load(stream)
        self.assertEqual(actual["CFBundleIdentifier"], "org.telegram.docs-lab.DocumentFastService")
        self.assertEqual(actual["CFBundleExecutable"], "DocumentFastService")

    def test_requires_exactly_one_output_directory(self):
        for arguments in [[], ["one", "two"]]:
            result = subprocess.run(["bash", str(ROOT / "signed-run.sh"), *arguments], capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(b"Usage:", result.stderr)

    def test_runner_exposes_parity_diagnostics_before_budget_report(self):
        source = (ROOT / "signed-run.sh").read_text()
        self.assertIn('cat "$lab_output/run.log"', source)
        self.assertLess(source.index('cat "$lab_output/run.log"'), source.index('python3 "$lab_root/budget.py"'))


if __name__ == "__main__":
    unittest.main()
