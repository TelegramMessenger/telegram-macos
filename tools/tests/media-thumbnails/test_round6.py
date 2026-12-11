from pathlib import Path
import struct
import subprocess
import tempfile
import unittest
from test_round4 import ROOT, NATIVE, swift
import test_backend
from test_backend import atom


def long_movie(source):
    def boxes(data):
        offset = 0
        while offset + 8 <= len(data):
            size, kind = struct.unpack_from('>I4s', data, offset)
            yield kind, data[offset + 8:offset + size]
            offset += size

    samples = 270000
    first_size = None
    first_offset = None

    def rewrite(data, video=True):
        nonlocal first_size, first_offset
        output = b''
        for kind, payload in boxes(data):
            if kind in (b'moov', b'trak', b'mdia', b'minf', b'stbl'):
                payload = rewrite(payload, b'vide' in payload if kind == b'trak' else video)
            elif kind in (b'mvhd', b'mdhd'):
                timescale = struct.unpack_from('>I', payload, 12)[0]
                payload = payload[:16] + struct.pack('>I', timescale * 9000) + payload[20:]
            elif kind == b'tkhd':
                payload = payload[:20] + struct.pack('>I', 9000000) + payload[24:]
            elif kind in (b'edts', b'ctts'):
                continue
            elif kind == b'stsz':
                if video:
                    first_size = struct.unpack_from('>I', payload, 4)[0] or struct.unpack_from('>I', payload, 12)[0]
                    payload = struct.pack('>III', 0, 0, samples) + struct.pack('>I', first_size) * samples
                else:
                    payload = struct.pack('>III', 0, 1, 450000)
            elif kind == b'stts':
                duration = struct.unpack_from('>I', payload, 12)[0]
                payload = struct.pack('>IIII', 0, 1, samples if video else 450000, duration)
            elif kind == b'stsc':
                payload = struct.pack('>IIIII', 0, 1, 1, samples if video else 450000, 1)
            elif kind == b'stco':
                if video:
                    first_offset = struct.unpack_from('>I', payload, 8)[0]
                payload = struct.pack('>III', 0, 1, 0)
            elif kind == b'stss':
                payload = struct.pack('>III', 0, 1, 1)
            output += atom(kind.decode(), payload)
        return output

    top = dict(boxes(source))
    metadata = atom('ftyp', top[b'ftyp']) + atom('moov', rewrite(top[b'moov']))
    offset = len(metadata) + 8
    position = metadata.index(b'stco') + 12
    metadata = metadata[:position] + struct.pack('>I', offset) + metadata[position + 4:]
    return metadata + struct.pack('>I4s', 8 + samples * first_size, b'mdat') + source[first_offset:first_offset + first_size]


class Round6Tests(unittest.TestCase):
    def test_content_identity_does_not_depend_on_resource_id(self):
        source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedMediaInput.swift').read_text()
        reader = 'final class IsolatedMediaThumbnailInput' + source.split('final class IsolatedMediaThumbnailInput', 1)[1].split('public final class IsolatedMediaResourceInput', 1)[0]
        support = Path(__file__).with_name('ThumbnailInputTests.swift').read_text().split('let directory =', 1)[0]
        program = '''
let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: directory) }
let path = directory.appendingPathComponent("one.mp4")
let copy = directory.appendingPathComponent("two.mp4")
let bytes = Data(repeating: 37, count: 32000)
try! bytes.write(to: path)
try! bytes.write(to: copy)
let first = IsolatedMediaThumbnailInput(path: path.path, identity: "resource-1", cancelled: { false })!
let second = IsolatedMediaThumbnailInput(path: copy.path, identity: "resource-2", cancelled: { false })!
let plain = IsolatedMediaThumbnailInput(path: copy.path, identity: nil, cancelled: { false })!
precondition(first.identity == second.identity && first.identity == plain.identity, "Identical crashing bytes must not escape quarantine under a new Telegram resource")
print("content identity survives new resource and path")
'''
        result = swift('import Foundation\nimport Darwin\nimport CommonCrypto\n' + support + reader + program)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_yuv_conversion_uses_the_playback_video_profile(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeImages.swift').read_text().split('    public static func preparedImage(', 1)[0] + '}\n'
        program = '''
for (width, height, primary, matrix) in [(1920, 1080, kCVImageBufferColorPrimaries_ITU_R_709_2, kCVImageBufferYCbCrMatrix_ITU_R_709_2), (640, 480, kCVImageBufferColorPrimaries_SMPTE_C, kCVImageBufferYCbCrMatrix_ITU_R_601_4)] {
    var storage: CVPixelBuffer?
    precondition(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &storage) == kCVReturnSuccess)
    let buffer = storage!
    CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, matrix, .shouldPropagate)
    CVPixelBufferLockBaseAddress(buffer, [])
    memset(CVPixelBufferGetBaseAddressOfPlane(buffer, 0), 100, CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) * height)
    memset(CVPixelBufferGetBaseAddressOfPlane(buffer, 1), 128, CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) * ((height + 1) / 2))
    CVPixelBufferUnlockBaseAddress(buffer, [])
    let expected = CVImageBufferCreateColorSpaceFromAttachments([kCVImageBufferColorPrimariesKey: primary, kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_sRGB, kCVImageBufferYCbCrMatrixKey: matrix] as CFDictionary)!.takeRetainedValue()
    let image = MediaDecodeImages.firstFrameImage(buffer, transform: .identity, aspect: 1, maximumSize: CGSize(width: 800, height: 800))!
    print("YUV profile", width, image.colorSpace as Any)
    fflush(stdout)
    precondition(CFEqual(image.colorSpace!, expected), "YUV first-frame pixels lost the display-referred video profile playback uses")
}
'''
        result = swift(source + program)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_long_video_index_is_admitted(self):
        source = ROOT / 'tools/tests/video-playback/fixtures/h264.mp4'
        with tempfile.TemporaryDirectory(prefix='thumbnail-long-') as directory:
            path = Path(directory) / 'long.mp4'
            path.write_bytes(long_movie(source.read_bytes()))
            test_backend.ThumbnailBackendTests.setUpClass()
            try:
                result = subprocess.run([str(test_backend.ThumbnailBackendTests.binary), 'production', str(path)], capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            finally:
                test_backend.ThumbnailBackendTests.tearDownClass()


if __name__ == '__main__':
    unittest.main()
