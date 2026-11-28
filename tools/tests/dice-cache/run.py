import argparse
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--scratch', type=Path, required=True)
parser.add_argument('--signal-kit', type=Path, default=root / 'submodules/telegram-ios/submodules/SSignalKit')
args = parser.parse_args()
args.scratch.mkdir(parents=True, exist_ok=True)
module_cache = args.scratch / 'module-cache'
signal_sources = sorted((args.signal_kit / 'SwiftSignalKit2/Source').glob('*.swift'))
if not signal_sources:
    parser.error('SwiftSignalKit sources are missing; pass --signal-kit pointing to an initialized checkout')
library = args.scratch / 'libSwiftSignalKit.dylib'
subprocess.run([
    'swiftc', '-swift-version', '5', '-module-cache-path', str(module_cache),
    '-emit-library', '-emit-module', '-module-name', 'SwiftSignalKit',
    *map(str, signal_sources), '-o', str(library),
], check=True)
sources = []
for name in ['DicePayloadCache.swift', 'EmojiPayloadData.swift']:
    source = (root / 'packages/DiceCache/Sources/DiceCache' / name).read_text()
    source = '\n'.join(line for line in source.splitlines() if line not in ['import TelegramCore', 'import Postbox'])
    path = args.scratch / name
    path.write_text(source)
    sources.append(path)
executable = args.scratch / 'dice-cache-tests'
subprocess.run([
    'swiftc', '-swift-version', '5', '-module-cache-path', str(module_cache),
    '-I', str(args.scratch), '-L', str(args.scratch), '-lSwiftSignalKit',
    '-Xlinker', '-rpath', '-Xlinker', str(args.scratch),
    *map(str, sources), str(Path(__file__).with_name('MediaFixtures.swift')),
    str(Path(__file__).with_name('main.swift')), '-o', str(executable),
], check=True)
subprocess.run([str(executable)], check=True)
catalog_directory = args.scratch / 'catalog'
catalog_directory.mkdir(parents=True, exist_ok=True)
catalog_main = catalog_directory / 'main.swift'
catalog_main.write_text(Path(__file__).with_name('CatalogTests.swift').read_text())
catalog_source = (root / 'packages/DiceCache/Sources/DiceCache/DiceCache.swift').read_text()
catalog_source = '\n'.join(line for line in catalog_source.splitlines() if line not in [
    'import TelegramCore', 'import Postbox', 'import TelegramTheme', 'import FoundationUtils',
])
catalog_path = catalog_directory / 'DiceCache.swift'
catalog_path.write_text(catalog_source)
catalog_support = [root / 'packages/DiceCache/Sources/DiceCache' / name for name in ['IdleReleaseHolder.swift', 'IdleItemCache.swift']]
catalog_executable = catalog_directory / 'dice-catalog-tests'
subprocess.run([
    'swiftc', '-swift-version', '5', '-module-cache-path', str(module_cache),
    '-I', str(args.scratch), '-L', str(args.scratch), '-lSwiftSignalKit',
    '-Xlinker', '-rpath', '-Xlinker', str(args.scratch),
    *map(str, sources), *map(str, catalog_support), str(Path(__file__).with_name('MediaFixtures.swift')),
    str(Path(__file__).with_name('CatalogFixtures.swift')), str(catalog_path),
    str(catalog_main), '-o', str(catalog_executable),
], check=True)
raise SystemExit(subprocess.run([str(catalog_executable)]).returncode)
