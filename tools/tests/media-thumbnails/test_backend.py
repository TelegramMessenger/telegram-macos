import os
from pathlib import Path
import struct
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]


def atom(kind, data):
    return struct.pack('>I4s', len(data) + 8, kind.encode()) + data


def movie(table):
    return atom('ftyp', b'isom\0\0\0\0isom') + atom('moov', atom('trak', atom('mdia', atom('minf', atom('stbl', table)))))


class ThumbnailBackendTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temporary = tempfile.TemporaryDirectory(prefix='thumbnail-backend-')
        cls.directory = Path(cls.temporary.name)
        cls.binary = cls.directory / 'test'
        backend = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeFFmpeg'
        ffmpeg = ROOT / 'core-xprojects/FFmpeg/build/ffmpeg'
        command = ['xcrun', 'clang', '-O2', '-I', str(backend), '-I', str(backend / 'include'), '-I', str(ffmpeg / 'include'), str(Path(__file__).with_name('ThumbnailBackendTests.c'))]
        if 'MDDecoderOpenThumbnailInput(' not in (backend / 'include/MediaDecodeFFmpeg.h').read_text():
            command += ['-DTHUMBNAIL_BASELINE']
        command += [str(ffmpeg / 'lib' / f'lib{name}.a') for name in ['avformat', 'avcodec', 'avutil', 'swresample']]
        command += [str(ROOT / f'core-xprojects/{name}/build/{name}/lib/{name}.a') for name in ['libvpx', 'libopus']]
        command += [str(ROOT / 'core-xprojects/dav1d/build/dav1d/lib/libdav1d.a')]
        for name in ['Foundation', 'CoreFoundation', 'CoreMedia', 'CoreVideo', 'VideoToolbox', 'AudioToolbox', 'IOSurface', 'Accelerate']:
            command += ['-framework', name]
        command += ['-lz', '-lbz2', '-liconv', '-o', str(cls.binary)]
        subprocess.run(command, check=True)

    @classmethod
    def tearDownClass(cls):
        cls.temporary.cleanup()

    def run_native(self, mode, paths):
        result = subprocess.run([str(self.binary), mode] + list(map(str, paths)), capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_native_grid_retains_six_frames_within_resident_bound(self):
        result = subprocess.run([str(self.binary), 'grid-resident', str(ROOT / 'submodules/telegram-ios/Telegram/WatchApp/Assets/SampleStickers/sticker_vp9.webm')], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        print(result.stdout.strip())

    def test_shared_budget_fits_grid_prefetch_and_presentation(self):
        self.run_native('stream-grid-budget', [ROOT / 'submodules/telegram-ios/Telegram/WatchApp/Assets/SampleStickers/sticker_vp9.webm'])

    def test_stream_working_memory_and_cached_pool_storage_are_reserved(self):
        self.run_native('stream-budget', [ROOT / 'tools/tests/video-playback/fixtures/h264.mp4'])

    def test_hardware_pixels_preserve_the_decoded_color_matrix(self):
        self.run_native('color', ['unused'])

    def test_h264_hevc_and_mpeg4_headers_do_not_decode_a_probe_frame(self):
        self.run_native('open', [ROOT / 'tools/tests/video-playback/fixtures/h264.mp4', ROOT / 'tools/tests/video-playback/fixtures/hevc.mp4', ROOT / 'submodules/telegram-ios/submodules/TgVoipWebrtc/BroadcastMedia/Tests/fixtures/mpeg4.mp4'])

    def test_first_packet_is_drained_without_allocating_a_reorder_queue(self):
        self.run_native('drain', [ROOT / 'tools/tests/video-playback/fixtures/h264.mp4'])

    def test_one_packet_preserves_the_original_decoders_first_frame_bytes(self):
        self.run_native('parity', [ROOT / 'tools/tests/video-playback/fixtures/h264.mp4', ROOT / 'tools/tests/video-playback/fixtures/hevc.mp4', ROOT / 'submodules/telegram-ios/submodules/TgVoipWebrtc/BroadcastMedia/Tests/fixtures/mpeg4.mp4'])

    def test_trimmed_preview_selects_an_available_sync_frame(self):
        self.run_native('sync', [Path(__file__).with_name('fixtures') / 'h264-trimmed.mp4'])

    def test_edit_list_selects_first_available_sync_frame(self):
        data = bytearray((ROOT / 'tools/tests/video-playback/fixtures/h264.mp4').read_bytes())
        position = data.index(b'elst')
        self.assertEqual(data[position + 4], 0)
        original = struct.unpack_from('>i', data, position + 16)[0]
        struct.pack_into('>i', data, position + 16, original + 4096)
        path = self.directory / 'trimmed.mp4'
        path.write_bytes(data)
        self.run_native('sync', [path])

    def test_source_limit_allows_codec_border_padding(self):
        self.run_native('padding', ['unused'])

    def test_thumbnail_avoids_hardware_session_startup(self):
        self.run_native('software', [ROOT / 'tools/tests/video-playback/fixtures/h264.mp4'])

    def test_working_memory_is_reserved_before_ffmpeg_parses(self):
        self.run_native('budget', [Path(__file__).with_name('fixtures') / 'prores.mov'])

    def test_mjpeg_quicktime_production_decode(self):
        self.run_native('production', [Path(__file__).with_name('fixtures') / 'mjpeg.mov'])

    def test_prores_production_decode_allocation_and_rgb_transfer(self):
        self.run_native('production', [Path(__file__).with_name('fixtures') / 'prores.mov'])

    def test_prores_ten_bit_planes_can_be_converted(self):
        self.run_native('prores', ['unused'])

    def test_partial_download_can_open_its_complete_header(self):
        path = self.directory / 'partial.mp4'
        path.write_bytes((ROOT / 'tools/tests/video-playback/fixtures/h264.mp4').read_bytes()[:32768])
        self.run_native('open', [path])

    def test_sample_table_bombs_are_rejected_before_ffmpeg_parses(self):
        paths = []
        tables = [atom('stsz', struct.pack('>III', 0, 1, 0x40000000)), atom('stco', struct.pack('>II', 0, 0x40000000)), atom('stts', struct.pack('>IIII', 0, 1, 0x40000000, 1)), atom('ctts', struct.pack('>IIII', 0, 1, 0x40000000, 1)), atom('stsc', struct.pack('>II', 0, 0x40000000)), atom('stss', struct.pack('>II', 0, 0x40000000))]
        tables += [atom('stsz', struct.pack('>III', 0, 1, 150000)) * 2, atom('stsz', struct.pack('>III', 0, 0x40000000, 1))]
        visual = bytes(78) + atom('esds', bytes(4) + bytes([5, 0xff, 0xff, 0xff, 0x7f]))
        tables += [atom('stsd', struct.pack('>II', 0, 1) + atom('mp4v', visual)), atom('trun', struct.pack('>II', 0, 0x40000000))]
        for index, table in enumerate(tables):
            path = self.directory / f'bomb-{index}.mp4'
            path.write_bytes(movie(table))
            paths.append(path)
        self.run_native('reject', paths)


if __name__ == '__main__':
    unittest.main()
