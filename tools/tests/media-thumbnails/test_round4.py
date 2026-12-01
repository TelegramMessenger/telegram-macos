import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]
NATIVE = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeFFmpeg'


def swift(program, sources=()):
    with tempfile.TemporaryDirectory(prefix='thumbnail-round4-') as directory:
        directory = Path(directory)
        (directory / 'main.swift').write_text(program)
        result = subprocess.run(['xcrun', 'swiftc', '-target', 'x86_64-apple-macos10.13'] + list(map(str, sources)) + [str(directory / 'main.swift'), '-o', str(directory / 'test')], capture_output=True, text=True, env=dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-p2-clang'))
        if result.returncode:
            raise AssertionError(result.stderr)
        return subprocess.run([str(directory / 'test')], capture_output=True, text=True)


class Round4Tests(unittest.TestCase):
    def test_watchdog_quarantine_persists_but_active_markers_do_not(self):
        program = '''import Foundation
let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: url) }
let key = String(repeating: "a", count: 64)
var policy = MediaDecodeFailurePolicy(poisonFile: url)
policy.record(key: key, marker: 1)
precondition(!policy.contains(key))
policy.record(key: key, marker: 3)
precondition(policy.contains(key), "Watchdog culprit must be terminal")
policy = MediaDecodeFailurePolicy(poisonFile: url)
precondition(policy.contains(key), "Watchdog quarantine must survive restart")
'''
        result = swift(program, [ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeFailurePolicy.swift'])
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_thumbnail_disconnect_attributes_identified_watchdogs(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeClient.swift').read_text()
        self.assertIn('marker == 2 || marker == 3', source)
        method = source.split('    public func firstFrame(', 1)[1].split('    public func thumbnail(', 1)[0]
        self.assertIn('entry.firstFrame = true', method)

    def test_fault_trailer_and_prores_description_survive_bounded_input(self):
        program = r'''#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef int32_t (*MDInputRead)(void *, int64_t, uint8_t *, int32_t);
#include "MediaDecodeThumbnailInput.h"
static int32_t read_file(void *context, int64_t offset, uint8_t *bytes, int32_t count) {
    FILE *file = context;
    fseek(file, offset, SEEK_SET);
    return (int32_t)fread(bytes, 1, count, file);
}
int main(int argc, char **argv) {
    FILE *file = fopen(argv[1], "rb");
    assert(file);
    fseek(file, 0, SEEK_END);
    MDThumbnailInput *input = thumbnail_input_create(file, ftell(file), read_file);
    assert(input && "17-byte native-fault trailer must reach decoder");
    thumbnail_input_free(input);
    fclose(file);
    uint8_t stsd[102] = {0};
    stsd[3] = sizeof(stsd);
    memcpy(stsd + 4, "stsd", 4);
    stsd[15] = 1;
    stsd[19] = 86;
    memcpy(stsd + 20, "apch", 4);
    MDThumbnailInput state = {0};
    assert(thumbnail_boxes(&state, stsd, sizeof(stsd), 0));
    assert(memcmp(stsd + 4, "stsd", 4) == 0 && "ProRes sample description was discarded");
    return 0;
}
'''
        with tempfile.TemporaryDirectory(prefix='thumbnail-fault-') as directory:
            directory = Path(directory)
            (directory / 'test.c').write_text(program)
            path = directory / 'fault.mp4'
            path.write_bytes((ROOT / 'tools/tests/video-playback/fixtures/h264.mp4').read_bytes() + b'MEDIA-LAB-FRAME01')
            subprocess.run(['xcrun', 'clang', '-DMEDIA_DECODE_LAB_FAULTS', '-I', str(NATIVE), str(directory / 'test.c'), '-o', str(directory / 'test')], check=True)
            result = subprocess.run([str(directory / 'test'), str(path)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_production_prores_decoder_is_enabled(self):
        source = (ROOT / 'core-xprojects/FFmpeg/ffmpeg/build.sh').read_text()
        self.assertIn('prores', re.search(r'--enable-decoder=([^\s]+)', source).group(1).split(','))

    def test_reduced_frame_preserves_native_color_conversion(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeImages.swift').read_text().split('    public static func preparedImage(', 1)[0] + '}\n'
        program = Path(__file__).with_name('ThumbnailColorTests.swift').read_text()
        result = swift(source + program)
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)

    def test_native_decoder_is_destroyed_before_rasterization(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeThumbnail.swift').read_text()
        method = '    static func renderFirstFrame(' + source.split('    static func renderFirstFrame(', 1)[1].split('    private static func renderFFmpeg(', 1)[0]
        program = Path(__file__).with_name('ThumbnailReleaseTests.swift').read_text().replace('METHOD', method)
        result = swift(program)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_fractional_output_bounds_crop_without_distorting_scale(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeImages.swift').read_text()
        method = source.split('    public static func firstFrameGeometry', 1)[1].split('    public static func firstFrameImage', 1)[0]
        result = swift('''import Foundation
import CoreGraphics
enum Images { static func firstFrameGeometry''' + method + '''}
let result = Images.firstFrameGeometry(size: CGSize(width: 1920, height: 1080), transform: .identity, aspect: 1, maximumSize: CGSize(width: 800, height: 800))!
precondition(result.1 == CGSize(width: 800, height: 449))
precondition(abs(result.0.a - result.0.d) < 0.000001, "Integer output bounds must not squeeze the image")
precondition(abs(CGPoint(x: 1920, y: 1080).applying(result.0).y - 450) < 0.000001)
''')
        self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == '__main__':
    unittest.main()
