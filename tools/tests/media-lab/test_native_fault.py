from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
backend = root / 'packages/MediaDecodeXPC/Sources/MediaDecodeFFmpeg'
transport = root / 'packages/MediaDecodeXPC/Sources/MediaDecodeTransport'
ffmpeg = root / 'core-xprojects/FFmpeg/build/ffmpeg'
voice = root / 'submodules/telegram-ios/submodules/TelegramVoip/Tests/Fixtures/listener-audio.ogg'
with tempfile.TemporaryDirectory(prefix='media-native-fault-') as scratch:
    scratch = Path(scratch)
    poison = scratch / 'fault.ogg'
    poison.write_bytes(voice.read_bytes() + b'MEDIA-LAB-SIGSEGV')
    first_frame = scratch / 'first-frame.ogg'
    first_frame.write_bytes(voice.read_bytes() + b'MEDIA-LAB-FRAME01')
    command = ['xcrun', 'clang', '-std=c11', '-O2', '-Wall', '-Wextra', '-Werror',
               '-I', str(backend / 'include'), '-I', str(transport / 'include'), '-I', str(ffmpeg / 'include'),
               str(backend / 'MediaDecodeFFmpeg.c'), str(transport / 'MediaDecodeTransport.c'), str(Path(__file__).with_name('native-fault.c'))]
    command += [str(ffmpeg / 'lib' / f'lib{name}.a') for name in ['avformat', 'avcodec', 'avutil', 'swresample']]
    command += [str(root / f'core-xprojects/{name}/build/{name}/lib/{name}.a') for name in ['libvpx', 'libopus']]
    command += [str(root / 'core-xprojects/dav1d/build/dav1d/lib/libdav1d.a')]
    for name in ['Foundation', 'CoreFoundation', 'CoreMedia', 'CoreVideo', 'VideoToolbox', 'AudioToolbox', 'IOSurface', 'Accelerate']:
        command += ['-framework', name]
    command += ['-lz', '-lbz2', '-liconv']
    for fault in [False, True]:
        binary = scratch / ('fault' if fault else 'production')
        subprocess.run(command + (['-DMEDIA_DECODE_LAB_FAULTS'] if fault else []) + ['-o', str(binary)], check=True)
        for callback in [False, True]:
            for dispatch in [False, True]:
                environment = dict(os.environ)
                environment.pop("MEDIA_FAULT_DISPATCH", None)
                environment.pop("MEDIA_FAULT_CALLBACK", None)
                if dispatch: environment["MEDIA_FAULT_DISPATCH"] = "1"
                if callback: environment["MEDIA_FAULT_CALLBACK"] = "1"
                subprocess.run([str(binary), str(voice), str(poison)], env=environment, check=True)
                environment["MEDIA_FAULT_FIRST_FRAME"] = "1"
                subprocess.run([str(binary), str(voice), str(first_frame)], env=environment, check=True)

        if fault:
            thumbnail = scratch / 'thumbnail.mp4'
            thumbnail.write_bytes((root / 'tools/tests/video-playback/fixtures/h264.mp4').read_bytes() + b'MEDIA-LAB-FRAME01')
            for dispatch in [False, True]:
                environment = dict(os.environ, MEDIA_FAULT_THUMBNAIL='1', MEDIA_FAULT_FIRST_FRAME='1')
                if dispatch: environment['MEDIA_FAULT_DISPATCH'] = '1'
                subprocess.run([str(binary), str(voice), str(thumbnail)], env=environment, check=True)
