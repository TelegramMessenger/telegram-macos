import os
from pathlib import Path
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/PollResultsUI/Sources/PollResultsUI/NewPollController.swift').read_text()
start = source.index('    let generateAndUpload:')
end = source.index('\n    let showAttachMenu:', start)
generate = source[start:end]
start = source.index('                guard let path = paths?.first else { return }', end)
start = source.index('\n', start) + 1
end = source.index('\n            }\n        }, itemImage:', start)
selection = source[start:end]
fixture = Path(__file__).with_name('ImportTests.swift').read_text().replace('__GENERATE__', generate).replace('__SELECTION__', selection)
with tempfile.TemporaryDirectory(prefix='poll-image-import-') as directory:
    directory = Path(directory)
    dependency = str(root / 'submodules/telegram-ios/submodules/SSignalKit')
    (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "PollImageImport", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "' + dependency + '")], targets: [.testTarget(name: "PollImageImportTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])\n')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/ImportTests.swift').write_text(fixture)
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(directory / 'modules'), SWIFTPM_MODULECACHE_OVERRIDE=str(directory / 'modules'))
    process = subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--build-system', 'native', '--jobs', '4', '-c', 'release'], env=env, text=True, capture_output=True)
    output = process.stdout + process.stderr
    log = Path('/private/tmp/images-poll-import-latest.log')
    log.write_text(output)
    for line in output.splitlines():
        if 'error:' in line or re.search(r'Test Case .* (passed|failed|skipped)', line) or 'Executed' in line:
            print(line)
    print(f'Full log: {log}')
    raise SystemExit(process.returncode)
