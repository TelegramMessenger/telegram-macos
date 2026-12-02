from pathlib import Path
import argparse
import subprocess
import struct
import re
import tempfile
from short_flac import write_short_flac

root = Path(__file__).resolve().parents[3]
backend = root / 'packages/MediaDecodeXPC/Sources/MediaDecodeFFmpeg'
ffmpeg = root / 'core-xprojects/FFmpeg/build/ffmpeg'


def prepare_backend_fixtures(scratch):
    short_flac = Path(scratch) / 'short.flac'
    write_short_flac(short_flac)
    sticker = (root / 'submodules/telegram-ios/Telegram/WatchApp/Assets/SampleStickers/sticker_vp9.webm').read_bytes()
    offset = sticker.index(bytes.fromhex('2383e384')) + 4
    fractional = []
    for rate in [7.5, 29.97]:
        data = bytearray(sticker)
        data[offset:offset + 4] = struct.pack('>f', rate)
        path = Path(scratch) / f'sticker-{rate}.webm'
        path.write_bytes(data)
        fractional.append(str(path))
    mirrored = Path(scratch) / 'mirrored.mp4'
    movie = bytearray((root / 'tools/tests/video-playback/fixtures/h264.mp4').read_bytes())
    track = movie.index(b'tkhd') + 4
    matrix_offset = track + (52 if movie[track] == 1 else 40)
    movie[matrix_offset:matrix_offset + 36] = struct.pack('>9i', -65536, 0, 0, 0, 65536, 0, 1920 * 65536, 0, 1073741824)
    mirrored.write_bytes(movie)
    return mirrored, short_flac, fractional


parser = argparse.ArgumentParser()
parser.add_argument('--large-video-read', action='store_true', help='Run only the large video packet input check')
options = parser.parse_args()

with tempfile.TemporaryDirectory(prefix='media-backend-') as scratch:
    binary = Path(scratch) / 'backend-tests'
    large_video = root / 'submodules/telegram-ios/Tests/CallUITest/Resources/test20.mp4'
    service = (root / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeService.swift').read_text()
    direct = re.search(r'entry.decoder = (MDDecoderOpen\w*)\(file.fileDescriptor, (!audio, hardware, ignoreEditList[^\n]*)\)', service)
    ranged = re.search(r'entry.decoder = (MDDecoderOpenInput\w*)\([\s\S]*?\}, (!audio, hardware, ignoreEditList[^\n]*)\)', service)
    def arguments(value):
        return value.split(', Unmanaged.', 1)[0].replace('!audio', 'video').replace('nil', 'NULL') + ', (void *)1, service_reserve_working'
    contract = Path(scratch) / 'service-open.h'
    assert direct[1] == 'MDDecoderOpenWithBudget' and ranged[1] == 'MDDecoderOpenInputWithBudget'
    contract.write_text('#include <stdbool.h>\n#include <stdint.h>\nstatic bool service_reserve_working(void *context, int64_t bytes) { return context && bytes > 0 && bytes <= 432 * 1024 * 1024; }\n' + f'#define SERVICE_OPEN(fd, video, hardware, ignoreEditList) {direct[1]}(fd, {arguments(direct[2])})\n#define SERVICE_OPEN_INPUT(fd, size, read, video, hardware, ignoreEditList) {ranged[1]}(fd, size, read, {arguments(ranged[2])})\n')
    command = ['xcrun', 'clang', '-std=c11', '-O2', '-Wall', '-Wextra', '-Werror',
               '-include', str(contract), '-I', str(backend / 'include'), '-I', str(backend), '-I', str(ffmpeg / 'include'),
               str(Path(__file__).with_name('backend-tests.c'))]
    command += [str(ffmpeg / 'lib' / f'lib{name}.a') for name in ['avformat', 'avcodec', 'avutil', 'swresample']]
    command += [str(root / f'core-xprojects/{name}/build/{name}/lib/{name}.a') for name in ['libvpx', 'libopus', 'dav1d']]
    command[-1] = str(root / 'core-xprojects/dav1d/build/dav1d/lib/libdav1d.a')
    for name in ['Foundation', 'CoreFoundation', 'CoreMedia', 'CoreVideo', 'VideoToolbox', 'AudioToolbox', 'IOSurface', 'Accelerate']:
        command += ['-framework', name]
    command += ['-lz', '-lbz2', '-liconv', '-o', str(binary)]
    subprocess.run(command, check=True)
    if options.large_video_read:
        subprocess.run([str(binary), str(large_video)], check=True)
        raise SystemExit(0)
    mirrored, short_flac, fractional = prepare_backend_fixtures(scratch)
    subprocess.run([str(binary), str(root / 'tools/tests/video-playback/fixtures/h264.mp4'),
                    str(root / 'tools/tests/video-playback/fixtures/hevc.mp4'),
                    str(root / 'submodules/telegram-ios/Telegram/WatchApp/Assets/SampleStickers/sticker_vp9.webm'),
                    str(root / 'submodules/telegram-ios/submodules/TelegramVoip/Tests/Fixtures/listener-audio.ogg'),
                    str(root / 'submodules/telegram-ios/submodules/TgVoipWebrtc/BroadcastMedia/Tests/fixtures/mpeg4.mp4'),
                    str(root / 'submodules/telegram-ios/submodules/TgVoipWebrtc/BroadcastMedia/Tests/fixtures/av1.mp4'), str(mirrored), str(short_flac)] + fractional + [str(large_video)], check=True)
