from pathlib import Path
import os
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class PixelDiagnosticsTests(unittest.TestCase):
    def test_pixel_failures_show_dimensions_channels_and_formats(self):
        source = (ROOT / 'Sources/DocsLab/main.swift').read_text()
        self.assertIn('func matchingPixels(', source)
        helpers = source[source.index('struct PDFPixels:'):source.index('func image(_ value:')]
        with tempfile.TemporaryDirectory() as directory:
            directory = Path(directory)
            fixture = directory / 'main.swift'
            fixture.write_text('import AppKit\n' + helpers + '''
func raster(_ width: Int, _ red: CGFloat) -> CGImage {
    let context = CGContext(data: nil, width: width, height: 2, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: red, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: 2))
    return context.makeImage()!
}
precondition(matchingPixels(raster(3, 1), raster(3, 1), name: "match"))
precondition(!matchingPixels(raster(3, 1), raster(4, 1), name: "dimensions"))
precondition(!matchingPixels(raster(3, 1), raster(3, 0), name: "channels"))
precondition(!matchingPixels(raster(3, 1), nil, name: "missing"))
''')
            env = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(directory / 'cache'))
            subprocess.run(['swiftc', str(fixture), '-o', str(directory / 'probe')], env=env, check=True)
            result = subprocess.run([str(directory / 'probe')], capture_output=True, text=True, check=True)
            for field in ['dimensions', 'channels', 'missing', 'bitmapInfo', 'colorSpace']:
                self.assertIn(field, result.stdout)


if __name__ == '__main__':
    unittest.main()
