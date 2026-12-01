import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[3]
backend = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeFFmpeg'
with tempfile.TemporaryDirectory(prefix='thumbnail-pixels-') as directory:
    directory = Path(directory)
    environment = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-p2-clang')
    (directory / 'module.modulemap').write_text('module MediaDecodeFFmpeg { header "' + str(backend / 'include/MediaDecodeFFmpeg.h') + '" export * }')
    objects = []
    for name in ['MediaDecodeFFmpeg', 'MediaDecodeTiming']:
        obj = directory / (name + '.o')
        subprocess.run(['xcrun', 'clang', '-O2', '-c', '-I', str(backend / 'include'), '-I', str(ROOT / 'core-xprojects/FFmpeg/build/ffmpeg/include'), str(backend / (name + '.c')), '-o', str(obj)], check=True, env=environment)
        objects.append(str(obj))
    (directory / 'main.swift').write_text(Path(__file__).with_name('ThumbnailPixelTests.swift').read_text())
    (directory / 'Thumbnail.swift').write_text((ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeThumbnail.swift').read_text().replace('import MediaDecodeXPC\n', ''))
    command = ['xcrun', 'swiftc', '-O', '-I', str(directory), str(ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeImages.swift'), str(ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeLab/ThumbnailMetrics.swift'), str(directory / 'Thumbnail.swift'), str(directory / 'main.swift')] + objects
    for folder, names in [('FFmpeg/build/ffmpeg/lib', ['avformat', 'avcodec', 'avutil', 'swresample']), ('libvpx/build/libvpx/lib', ['vpx']), ('libopus/build/libopus/lib', ['opus']), ('dav1d/build/dav1d/lib', ['dav1d'])]:
        command += ['-L', str(ROOT / 'core-xprojects' / folder)] + ['-l' + name for name in names]
    for name in ['Foundation', 'CoreFoundation', 'CoreMedia', 'CoreVideo', 'VideoToolbox', 'AudioToolbox', 'IOSurface', 'Accelerate', 'CoreImage', 'AVFoundation']:
        command += ['-framework', name]
    command += ['-lz', '-lbz2', '-liconv', '-o', str(directory / 'test')]
    subprocess.run(command, check=True, env=environment)
    fixtures = Path(os.environ.get('MEDIA_LAB_FIXTURE_DIR', ROOT / 'tools/tests/video-playback/fixtures'))
    paths = [fixtures / (name + '.mp4') for name in ['h264', 'hevc', 'h264-rotated']]
    paths += [fixtures / 'mpeg4.mp4' if (fixtures / 'mpeg4.mp4').exists() else ROOT / 'submodules/telegram-ios/submodules/TgVoipWebrtc/BroadcastMedia/Tests/fixtures/mpeg4.mp4']
    paths += [fixtures / name if (fixtures / name).exists() else Path(__file__).with_name('fixtures') / name for name in ['prores.mov', 'h264-trimmed.mp4', 'mjpeg.mov']]
    subprocess.run([str(directory / 'test')] + list(map(str, paths)), check=True)
