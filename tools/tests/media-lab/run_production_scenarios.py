import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import shlex
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[3]
BETA = '2e2f1ee125122923c72ff9916c646e0ddf0daff6'


def block(text, marker):
    start = text.index(marker)
    end = text.index('{', start) + 1
    depth = 1
    while depth:
        depth += (text[end] == '{') - (text[end] == '}')
        end += 1
    return text[start:end]


def baseline_sources():
    def read(path):
        return subprocess.check_output(['git', 'show', BETA + ':' + path], cwd=ROOT, text=True)
    original = read('packages/TelegramMedia/Sources/ChunkMediaPlayerV2.swift')
    player = original[original.index('public final class ChunkMediaPlayerV2:'):]
    description = block(player, '    public enum SourceDescription')
    player = player.replace(description, '    public typealias SourceDescription = ProductionChunkMediaPlayer.SourceDescription')
    player = player.replace('ChunkMediaPlayerV2', 'BaselineChunkMediaPlayerV2').replace('TelegramMedia.BaselineChunkMediaPlayerV2', 'TelegramMedia.ChunkMediaPlayerV2')
    player = player.replace('ChunkMediaPlayerExternalSourceImpl', 'BaselineExternalSource')
    external = block(original, 'private final class ChunkMediaPlayerExternalSourceImpl').replace('ChunkMediaPlayerExternalSourceImpl', 'BaselineExternalSource')
    imports = '\n'.join(line for line in original.splitlines() if line.startswith('import '))
    callers = read('packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift')
    thumbnail = callers.split('private func fetchCachedVideoFirstFrameRepresentation(account: Account, resource: MediaResource, resourceData:', 1)[1]
    thumbnail = '            let asset =' + thumbnail.split('            let asset =', 1)[1].split('            var randomId:', 1)[0]
    return imports + '\n@testable import TelegramMedia\nimport class TelegramMedia.ChunkMediaPlayerV2\nimport var TelegramMedia.internal_isHardwareAv1Supported\npublic typealias ProductionChunkMediaPlayer = ChunkMediaPlayerV2\n' + external + '\n' + player + '\nfunc baselineThumbnail(path: String) throws -> CGImage {\nlet resourceData = (storagePath: path, unused: 0)\n' + thumbnail + 'return fullSizeImage\n}\n'


def production_inputs():
    derived = Path(os.environ.get('MEDIA_LAB_APP_DERIVED_DATA', str(ROOT / '.build/Xcode')))
    build_log = os.environ.get('MEDIA_LAB_APP_BUILD_LOG')
    if not build_log:
        raise RuntimeError('Production scenarios require MEDIA_LAB_APP_BUILD_LOG and MEDIA_LAB_APP_DERIVED_DATA for a current prebuilt Debug app; this runner never builds the app')
    contents = derived / 'Build/Products/Debug/Telegram.app/Contents'
    library = contents / 'MacOS/Telegram.debug.dylib'
    if not library.is_file():
        raise RuntimeError('Current prebuilt Telegram.debug.dylib is missing')
    sources = list((ROOT / 'packages/TelegramMedia/Sources').rglob('*.swift'))
    sources += list((ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC').glob('*.swift'))
    if any(source.stat().st_mtime > library.stat().st_mtime for source in sources):
        raise RuntimeError('Prebuilt app predates production sources; rebuild it outside this track before running the lab')
    flags = None
    for line in Path(build_log).read_text().splitlines():
        if 'builtin-SwiftDriver' in line and '-module-name TelegramMedia ' in line:
            tokens = shlex.split(line)
            flags = []
            for index, token in enumerate(tokens[:-1]):
                if token in ['-I', '-F', '-Xcc']:
                    flags.extend(tokens[index:index + 2])
    if flags is None or str(ROOT) not in Path(build_log).read_text():
        raise RuntimeError('Build log does not identify TelegramMedia from this worktree')
    return contents, library, sources, flags


def preflight(output):
    report = {'ready': False, 'build_log': os.environ.get('MEDIA_LAB_APP_BUILD_LOG'),
              'derived_data': os.environ.get('MEDIA_LAB_APP_DERIVED_DATA', str(ROOT / '.build/Xcode'))}
    try:
        _, library, sources, _ = production_inputs()
        report.update(ready=True, library=str(library), source_count=len(sources))
    except Exception as error:
        report['error'] = str(error)
        raise
    finally:
        output.mkdir(parents=True, exist_ok=True)
        (output / 'production-prerequisites.json').write_text(json.dumps(report, indent=2) + '\n')


def run(output, fixtures):
    identity = os.environ.get('IMAGE_LAB_SIGN_IDENTITY', '')
    if not identity or identity == '-':
        raise RuntimeError('IMAGE_LAB_SIGN_IDENTITY must name the driver signing identity')
    contents, library, sources, flags = production_inputs()
    bundle = output / 'ProductionScenarios.app'
    executable = bundle / 'Contents/MacOS/ProductionScenarios'
    executable.parent.mkdir(parents=True, exist_ok=True)
    helper_source = output / 'MediaDecodeLab.app/Contents/XPCServices'
    helpers = bundle / 'Contents/XPCServices'
    if helpers.exists():
        shutil.rmtree(helpers)
    shutil.copytree(helper_source, helpers)
    (bundle / 'Contents/Info.plist').write_bytes(plistlib.dumps(dict(CFBundleIdentifier='org.telegram.MediaDecodeLab.Production', CFBundleName='ProductionScenarios', CFBundleExecutable='ProductionScenarios', CFBundlePackageType='APPL', CFBundleVersion='1', LSUIElement=True)))
    baseline = output / 'BaselineChunkMediaPlayerV2.swift'
    baseline.write_text(baseline_sources())
    main = output / 'main.swift'
    main.write_text('import AppKit\nNSApplication.shared.setActivationPolicy(.accessory)\nDispatchQueue.main.async {\ndo {\ntry runProductionScenarios(fixtures: URL(fileURLWithPath: CommandLine.arguments[1]), output: URL(fileURLWithPath: CommandLine.arguments[2]))\nexit(0)\n} catch { fputs("Production scenarios: \\(error)\\n", stderr); exit(1) }\n}\nNSApplication.shared.run()\n')
    command = ['xcrun', 'swiftc', '-swift-version', '5', '-module-name', 'ProductionScenarios', '-target', platform.machine() + '-apple-macos14.4', '-module-cache-path', str(output / 'production-cache'), *flags,
               str(baseline), str(Path(__file__).with_name('ProductionScenarios.swift')), str(main), str(library),
               '-Xlinker', '-rpath', '-Xlinker', str(contents / 'MacOS'), '-Xlinker', '-rpath', '-Xlinker', str(contents / 'Frameworks'), '-o', str(executable)]
    subprocess.run(command, check=True)
    subprocess.run(['codesign', '--force', '--sign', identity, '--options', 'runtime', str(bundle)], check=True)
    subprocess.run(['codesign', '--verify', '--deep', '--strict', str(bundle)], check=True)
    report_path = output / 'production-scenarios.json'
    memory_path = output / 'production-memory.json'
    measured = subprocess.run([sys.executable, str(Path(__file__).with_name('monitor_memory.py')), str(memory_path), str(executable), str(fixtures), str(report_path)])
    report = json.loads(report_path.read_text())
    report.update(source_verified=True, baseline_verified=True, baseline_revision=BETA,
                  memory=json.loads(memory_path.read_text()),
                  source_sha256={str(source.relative_to(ROOT)): hashlib.sha256(source.read_bytes()).hexdigest() for source in sources},
                  baseline_sha256=hashlib.sha256(baseline.read_bytes()).hexdigest())
    report_path.write_text(json.dumps(report, indent=2) + '\n')
    if measured.returncode:
        raise RuntimeError('Production scenarios or their service memory exceeded the release budget')


if __name__ == '__main__':
    if len(sys.argv) == 3 and sys.argv[1] == '--preflight':
        try:
            preflight(Path(sys.argv[2]))
        except Exception as error:
            raise SystemExit(str(error))
        raise SystemExit(0)
    if len(sys.argv) != 3:
        raise SystemExit('Usage: run_production_scenarios.py OUTPUT_DIRECTORY FIXTURE_DIRECTORY')
    output, fixtures = map(Path, sys.argv[1:])
    try:
        run(output, fixtures)
    except Exception as error:
        (output / 'production-scenarios.json').write_text(json.dumps({'error': str(error), 'source_verified': False, 'baseline_verified': False, 'scenarios': []}, indent=2) + '\n')
        raise SystemExit(str(error))
