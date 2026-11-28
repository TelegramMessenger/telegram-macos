import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]


class RenderBudgetTests(unittest.TestCase):
    def test_4k_rgb_storage_is_covered_by_working_reservation(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeImages.swift').read_text().split('    public static func preparedImage(', 1)[0] + '}\n'
        source = source.replace('guard let image = thumbnailImage(buffer)', 'guard let image = trackedImage(buffer)')
        program = '''import Foundation
import CoreVideo
import VideoToolbox
var convertedPixels = 0
func trackedImage(_ buffer: CVPixelBuffer) -> CGImage? {
    convertedPixels = CVPixelBufferGetWidth(buffer) * CVPixelBufferGetHeight(buffer)
    return MediaDecodeImages.thumbnailImage(buffer)
}
var buffer: CVPixelBuffer?
precondition(CVPixelBufferCreate(nil, 3840, 2160, kCVPixelFormatType_32BGRA, nil, &buffer) == kCVReturnSuccess)
let image = MediaDecodeImages.firstFrameImage(buffer!, transform: .identity, aspect: 1, maximumSize: CGSize(width: 800, height: 800))
precondition(image != nil)
precondition(convertedPixels == 3840 * 2160)
let rgbBytes = convertedPixels * 4
let sourceAndRGBBytes = convertedPixels * 6 + 800 * 800 * 4
let reservation = ((3840 + 159) & ~31) * ((2160 + 159) & ~31) * 8 + 8 * 1024 * 1024 + 800 * 800 * 8
precondition(sourceAndRGBBytes <= reservation)
print("4K RGB bytes", rgbBytes, "source/render bound", sourceAndRGBBytes, "reservation", reservation)
'''
        with tempfile.TemporaryDirectory(prefix='thumbnail-render-budget-') as directory:
            directory = Path(directory)
            (directory / 'Images.swift').write_text(source)
            (directory / 'main.swift').write_text(program)
            subprocess.run(['xcrun', 'swiftc', '-O', '-target', 'x86_64-apple-macos10.13', str(directory / 'Images.swift'), str(directory / 'main.swift'), '-o', str(directory / 'test')], check=True, env=dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-p2-clang'))
            result = subprocess.run([str(directory / 'test')], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            print(result.stdout.strip())


if __name__ == '__main__':
    unittest.main()
