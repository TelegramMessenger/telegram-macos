import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--baseline', action='store_true')
parser.add_argument('--scratch-path', type=Path)
args = parser.parse_args()
workspace = args.scratch_path or Path(tempfile.mkdtemp(prefix='image-cache-paint-'))
workspace.mkdir(parents=True, exist_ok=True)
package = workspace / 'TGUIKit'
shutil.rmtree(package, ignore_errors=True)
original = root / 'packages/TGUIKit'
shutil.copytree(original, package, ignore=shutil.ignore_patterns('.build', '.swiftpm'))
manifest = package / 'Package.swift'
manifest.write_text(re.sub(r'path: "(\.\./[^"]+)"', lambda match: f'path: "{(original / match.group(1)).resolve()}"', manifest.read_text()))
tests = package / 'Tests/TGUIKitTests'
shutil.rmtree(tests)
tests.mkdir()
for name in ['TGUIKitTestBootstrap.swift', 'ImageCachePaintTests.swift', 'ImageDecodePreparationTests.swift', 'ImageDownsamplingTests.swift', 'TransformImageViewTests.swift', 'LegacyTransformImageView.swift', 'ViewSnapshot.swift']:
    shutil.copy2(original / 'Tests/TGUIKitTests' / name, tests)
avatar = (root / 'packages/TelegramUtils/Sources/TelegramUtils/PeerAvatarImage.swift').read_text()
start = avatar.index('                    let loadDataSignal = imageData')
end = avatar.index('\n                    let img = loadDataSignal', start)
helper = 'private func avatarImagePreparation(_ imageData: Signal<(Data?, Bool, Bool), NoError>, displayDimensions: CGSize, scale: CGFloat, synchronousLoad: Bool, client: ImageDecodeClient) -> Signal<(Data?, Bool, Bool), NoError> {\n'
helper += avatar[start:end].replace('ImageDecodeClient.shared', 'client') + '\nreturn loadDataSignal\n}\n'
fixture = Path(__file__).with_name('AvatarImagePreparationTests.swift').read_text()
(tests / 'AvatarImagePreparationTests.swift').write_text(fixture.replace('__PREPARATION__', helper))
if args.baseline:
    source = package / 'Sources/TransformImageView.swift'
    text = source.read_text()
    start = text.index('            if synchronousLoad && Thread.isMainThread {')
    end = text.index('            return .single((data, arguments))', start)
    source.write_text(text[:start] + text[end:])
environment = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(workspace / 'module-cache'), SWIFTPM_MODULECACHE_OVERRIDE=str(workspace / 'module-cache'), IMAGE_CACHE_PAINT_BASELINE='1' if args.baseline else '0')
command = ['swift', 'test', '--package-path', str(package), '--scratch-path', str(workspace / 'build'), '--disable-sandbox', '--build-system', 'native', '--jobs', '4', '--cache-path', str(workspace / 'cache'), '-c', 'release']
if args.baseline:
    command.extend(['--filter', 'ImageCachePaintTests'])
process = subprocess.run(command, env=environment, text=True, capture_output=True)
output = process.stdout + process.stderr
(workspace / 'test.log').write_text(output)
for line in output.splitlines():
    if line.startswith('IMAGE_CACHE_PAINT') or ' error: ' in line or line.startswith('error:') or re.search(r'Test Case .* (passed|failed|skipped)', line) or 'Executed' in line:
        print(line)
print(f'Full log: {workspace / "test.log"}')
raise SystemExit(process.returncode)
