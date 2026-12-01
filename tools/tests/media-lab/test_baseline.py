import importlib.util
from pathlib import Path
import tempfile
import unittest


class BaselineTests(unittest.TestCase):
    def test_beta_decoder_sources_are_extracted_without_modification(self):
        script = Path(__file__).with_name("prepare_baseline.py")
        self.assertTrue(script.is_file(), "The lab needs an independent pinned beta decoder")
        spec = importlib.util.spec_from_file_location("prepare_baseline", script)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        repo = Path(__file__).resolve().parents[3]
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory)
            result = module.prepare(repo, output)
            self.assertEqual(result["beta_revision"], "8c4109ea0")
            self.assertGreaterEqual(len(result["source_sha256"]), 30)
            for target, source in result["sources"].items():
                self.assertEqual((output / target).read_bytes(), module.git_bytes(repo / "submodules/telegram-ios", result["media_revision"], source))
            export = module.git_bytes(repo, module.BETA, 'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditVideoExport.swift')
            self.assertEqual((output / 'baseline-EditVideoExport.swift').read_bytes(), export)
            self.assertIn('export_source_sha256', result)
            decoder = (output / "Sources/MediaLabBeta/SoftwareVideoSource.swift").read_text()
            self.assertIn("FFMpegAVFormatContext()", decoder)
            self.assertNotIn("MDDecoderOpen", decoder)


if __name__ == "__main__":
    unittest.main()
