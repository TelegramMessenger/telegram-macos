import hashlib
import json
import re
from pathlib import Path
import shlex
import shutil
import subprocess
import sys

root = Path(__file__).resolve().parents[3]
ffmpeg = root / 'core-xprojects/FFmpeg'
source = root / 'submodules/telegram-ios/submodules/ffmpeg/Sources/FFMpeg'
cache = ffmpeg / 'build/media-codecs'
configuration = (ffmpeg / 'ffmpeg/build.sh').read_bytes()
stamp = hashlib.sha256(configuration + b'media-codecs-v1').hexdigest()
marker = cache / 'complete'
libraries = ['avcodec', 'avformat', 'avutil', 'swresample']

def output_hashes():
    try:
        return {f'lib{name}.a': hashlib.sha256((ffmpeg / f'build/ffmpeg/lib/lib{name}.a').read_bytes()).hexdigest() for name in libraries}
    except OSError:
        return None

try:
    recorded = json.loads(marker.read_text())
except (OSError, ValueError):
    recorded = None
actual = output_hashes()
if actual is not None and recorded == {'configuration': stamp, 'outputs': actual}:
    print('Media decoder dependencies are current')
    raise SystemExit(0)
cache.mkdir(parents=True, exist_ok=True)
architectures = subprocess.check_output(['xcrun', 'lipo', '-archs', str(ffmpeg / 'build/ffmpeg/lib/libavcodec.a')], text=True).split()
for architecture in architectures:
    original = (ffmpeg / f'build/scratch/{architecture}/ffbuild/config.mak').read_text()
    flags = shlex.split(next(line.split('=', 1)[1] for line in original.splitlines() if line.startswith('FFMPEG_CONFIGURATION=')))
    old_root = next(value.split('=', 1)[1].split('/core-xprojects/')[0] for value in flags if value.startswith('--prefix='))
    prefix = cache / f'install-{architecture}'
    flags = [value.replace(old_root, str(root)).replace('/core-xprojects/ffmpeg/', '/core-xprojects/FFmpeg/') for value in flags if not value.startswith('--prefix=')]
    flags = [value for value in flags if not value.startswith('--enable-decoder=')]
    flags += re.findall(r'--enable-decoder=[^\s]+', configuration.decode()) + ['--enable-decoder=av1', f'--prefix={prefix}']
    directory = cache / architecture
    directory.mkdir(exist_ok=True)
    log_path = cache / f'{architecture}.log'
    with log_path.open('w') as log:
        configure = source / 'ffmpeg-8.1.2/configure'
        for command in [[str(configure)] + flags, ['make', '-j4', 'install']]:
            result = subprocess.run(command, cwd=directory, stdout=log, stderr=subprocess.STDOUT)
            if result.returncode:
                print(log_path.read_text()[-12000:], file=sys.stderr)
                raise SystemExit(result.returncode)
for name in libraries:
    output = cache / f'lib{name}.a'
    subprocess.run(['xcrun', 'lipo', '-create'] + [str(cache / f'install-{arch}/lib/lib{name}.a') for arch in architectures] + ['-output', str(output)], check=True)
    shutil.copyfile(output, ffmpeg / f'build/ffmpeg/lib/lib{name}.a')
marker.write_text(json.dumps({'configuration': stamp, 'outputs': output_hashes()}, sort_keys=True))
print('Rebuilt production decoders and the deferred AV1 diagnostic decoder for ' + ', '.join(architectures))
