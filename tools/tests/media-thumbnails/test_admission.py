import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]


class ThumbnailAdmissionTests(unittest.TestCase):
    def test_invalidation_cancels_the_active_thumbnail_input(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeService.swift').read_text()
        invalidation = source.split('    func invalidate() {', 1)[1].split('    private static let prewarmed', 1)[0]
        self.assertIn('thumbnailInputs.removeAll()', invalidation)
        self.assertIn('input.cancel()', invalidation)
        method = source.split('    func firstFrame(', 1)[1].split('    func thumbnail(', 1)[0]
        self.assertIn('thumbnailInputs[token] = reader', method)
        self.assertIn('thumbnailInputs.removeValue(forKey: token)', method)

    def test_64_concurrent_previews_release_decoder_before_reply(self):
        server = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer'
        source = (server / 'MediaDecodeService.swift').read_text()
        admission = next(line for line in source.splitlines() if 'private static let firstFrameAdmission' in line)
        method = '    func firstFrame(' + source.split('    func firstFrame(', 1)[1].split('    func thumbnail(', 1)[0]
        program = Path(__file__).with_name('ThumbnailAdmissionTests.swift').read_text().replace('ADMISSION', admission).replace('FIRST_FRAME', method)
        with tempfile.TemporaryDirectory(prefix='thumbnail-admission-') as directory:
            directory = Path(directory)
            (directory / 'main.swift').write_text(program)
            result = subprocess.run(['xcrun', 'swiftc', '-target', 'x86_64-apple-macos10.13', str(server / 'MediaDecodeResources.swift'), str(directory / 'main.swift'), '-o', str(directory / 'test')], capture_output=True, text=True, env=dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-p2-clang'))
            self.assertEqual(result.returncode, 0, result.stderr)
            result = subprocess.run([str(directory / 'test')], capture_output=True, text=True, timeout=15)
            self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == '__main__':
    unittest.main()
