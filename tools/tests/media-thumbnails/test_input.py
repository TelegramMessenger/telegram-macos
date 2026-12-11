import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]


class ThumbnailInputTests(unittest.TestCase):
    def test_snapshot_growth_cancellation_and_bounded_preparation(self):
        source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedMediaInput.swift').read_text()
        self.assertIn('final class IsolatedMediaThumbnailInput', source)
        reader = source.split('final class IsolatedMediaThumbnailInput', 1)[1].split('public final class IsolatedMediaResourceInput', 1)[0]
        support = Path(__file__).with_name('ThumbnailInputTests.swift').read_text()
        with tempfile.TemporaryDirectory(prefix='thumbnail-input-') as directory:
            directory = Path(directory)
            (directory / 'main.swift').write_text('import Foundation\nimport Darwin\nimport CommonCrypto\n' + support + '\nfinal class IsolatedMediaThumbnailInput' + reader)
            result = subprocess.run(['xcrun', 'swiftc', '-target', 'x86_64-apple-macos10.13', str(directory / 'main.swift'), '-o', str(directory / 'test')], capture_output=True, text=True, env=dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-p2-clang'))
            self.assertEqual(result.returncode, 0, result.stderr)
            result = subprocess.run([str(directory / 'test')], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == '__main__':
    unittest.main()
