import argparse
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--scratch', type=Path, required=True)
args = parser.parse_args()
args.scratch.mkdir(parents=True, exist_ok=True)
core = root / 'submodules/telegram-ios/submodules/TelegramCore'
cache = args.scratch / 'module-cache'
base = ['swiftc', '-swift-version', '5', '-module-cache-path', str(cache)]
module = base + ['-emit-library', '-emit-module', '-enable-testing', '-I', str(args.scratch), '-L', str(args.scratch)]
subprocess.run(module + ['-module-name', 'FlatBuffers', *map(str, sorted((core / 'FlatBuffers/Sources').glob('*.swift'))), '-o', str(args.scratch / 'libFlatBuffers.dylib')], check=True)
generated = args.scratch / 'generated'
generated.mkdir(exist_ok=True)
subprocess.run([str(root / 'scripts/flatc'), '--require-explicit-ids', '--swift', '-o', str(generated), *map(str, sorted((core / 'FlatSerialization/Models').glob('*.fbs')))], check=True)
subprocess.run(module + ['-module-name', 'FlatSerialization', '-lFlatBuffers', *map(str, sorted(generated.glob('*.swift'))), '-o', str(args.scratch / 'libFlatSerialization.dylib')], check=True)
source = (core / 'Sources/SyncCore/SyncCore_TelegramMediaFile.swift').read_text()
start = source.index('    public struct Accessor: Equatable {')
end = source.index('    enum CodingKeys:', start)
accessor = args.scratch / 'Accessor.swift'
accessor.write_text('import Foundation\nimport FlatBuffers\nimport FlatSerialization\n\nextension TelegramMediaFile {\n' + source[start:end] + '}\n')
source = (core / 'Sources/SyncCore/SyncCore_StickerPackItem.swift').read_text().replace('import Postbox\n', '')
sticker = args.scratch / 'StickerPackItem.swift'
sticker.write_text(source)
main = args.scratch / 'main.swift'
main.write_text(Path(__file__).with_name('StickerStorageTests.swift').read_text())
developer = Path(subprocess.check_output(['xcode-select', '-p'], text=True).strip())
frameworks = developer / 'Platforms/MacOSX.platform/Developer/Library/Frameworks'
libraries = developer / 'Platforms/MacOSX.platform/Developer/usr/lib'
executable = args.scratch / 'sticker-storage-tests'
subprocess.run(base + ['-I', str(libraries), '-L', str(libraries), '-Xlinker', '-rpath', '-Xlinker', str(libraries), '-F', str(frameworks), '-Xlinker', '-rpath', '-Xlinker', str(frameworks), '-I', str(args.scratch), '-L', str(args.scratch), '-lFlatBuffers', '-lFlatSerialization', '-Xlinker', '-rpath', '-Xlinker', str(args.scratch), str(Path(__file__).with_name('StickerStorageFixtures.swift')), str(accessor), str(sticker), str(main), '-o', str(executable)], check=True)
raise SystemExit(subprocess.run([str(executable)]).returncode)
