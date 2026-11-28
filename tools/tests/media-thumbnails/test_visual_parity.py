import os
from pathlib import Path
import subprocess
import unittest


class VisualParityTests(unittest.TestCase):
    def test_signed_run_keeps_full_resolution_reference(self):
        root = Path(__file__).resolve().parents[3]
        source = (root / 'packages/MediaDecodeXPC/Sources/MediaDecodeLab/Thumbnail.swift').read_text()
        self.assertIn('baseline-full', source)
        self.assertIn('full_resolution_selected_time', source)
        runner = (root / 'tools/tests/media-lab/signed-run.sh').read_text()
        self.assertIn('visual_parity_status=$?', runner)
        self.assertIn('if [ "$visual_parity_status" -ne 0 ]; then budget_status=1; fi', runner)

    @unittest.skipUnless(os.environ.get("MEDIA_THUMBNAIL_BASELINE_DIR"), "Requires baseline artifacts from the same signed fixture run")
    def test_received_video_corpus_matches_native_thumbnails(self):
        result = subprocess.run(['python3', str(Path(__file__).with_name('run-pixels.py'))], capture_output=True, text=True, env=os.environ)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(result.stdout.count('MAE '), 7)
        print(result.stdout)


if __name__ == '__main__':
    unittest.main()
