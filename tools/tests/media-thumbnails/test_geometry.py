import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]


class GeometryTests(unittest.TestCase):
    def test_beta_rounding_rotation_and_reflection(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeImages.swift').read_text()
        method = source.split('    public static func firstFrameGeometry', 1)[1].split('    public static func firstFrameImage', 1)[0]
        program = '''import Foundation
import CoreGraphics
enum Images { static func firstFrameGeometry''' + method + '''}
let limit = CGSize(width: 800, height: 800)
let landscape = Images.firstFrameGeometry(size: CGSize(width: 1920, height: 1080), transform: .identity, aspect: 1, maximumSize: limit)!
precondition(landscape.1 == CGSize(width: 800, height: 449), "Preserve the signed baseline integral dimensions")
let portrait = Images.firstFrameGeometry(size: CGSize(width: 1920, height: 1080), transform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0), aspect: 1, maximumSize: limit)!
precondition(portrait.1 == CGSize(width: 449, height: 800))
let topLeft = CGPoint(x: 0, y: 1080).applying(portrait.0)
precondition(topLeft.x == 450 && topLeft.y == 800)
let unscaled = Images.firstFrameGeometry(size: CGSize(width: 320, height: 240), transform: .identity, aspect: 1, maximumSize: limit)!
precondition(unscaled.1 == CGSize(width: 320, height: 240))
let reflected = Images.firstFrameGeometry(size: CGSize(width: 20, height: 10), transform: CGAffineTransform(scaleX: -1, y: 1), aspect: 2, maximumSize: limit)!
precondition(reflected.1 == CGSize(width: 40, height: 10))
precondition(CGPoint.zero.applying(reflected.0) == CGPoint(x: 40, y: 0))
print("landscape rounding, rotated corners, anamorphic reflection passed")
'''
        with tempfile.TemporaryDirectory(prefix='thumbnail-geometry-') as directory:
            directory = Path(directory)
            (directory / 'main.swift').write_text(program)
            subprocess.run(['xcrun', 'swiftc', '-target', 'x86_64-apple-macos10.13', str(directory / 'main.swift'), '-o', str(directory / 'test')], check=True, env=dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-p2-clang'))
            result = subprocess.run([str(directory / 'test')], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == '__main__':
    unittest.main()
