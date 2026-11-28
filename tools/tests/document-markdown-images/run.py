from pathlib import Path
import sys
import argparse
import json
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(root / 'tools/tests'))
from document_phase_one_sources import deferred_repository
root = deferred_repository(root)
parser = argparse.ArgumentParser()
parser.add_argument('--filter')
args = parser.parse_args()
source = (root / 'packages/InstantPageUI/Sources/InstantPageUI/MarkdownInstantPage.swift').read_text()
limits = source[source.index('private struct MarkdownSafetyLimits {'):source.index('private let markdownSafetyLimits')]
resolver = source[source.index('private func markdownResolveImageSource('):source.index('private func markdownImageCaption(')]
fixture = Path(__file__).with_name('MarkdownImageTests.swift').read_text().replace('__LIMITS__', limits).replace('__RESOLVER__', resolver)
preparation = source[source.index('private func markdownPrepareDataImages('):source.index('private func markdownResolveImageSource(')]
image_url = source[source.index('private func markdownImageURL('):source.index('private func markdownPrepareDataImages(')]
fixture += Path(__file__).with_name('MarkdownAsyncTests.swift').read_text().replace('__PREPARATION__', image_url + preparation)
webpage = source[source.index('public func markdownWebpage(context:'):source.index('@available(macOS 12.0, *)\npublic func markdownInstantPage(')].replace('public func', 'private func')
fixture += Path(__file__).with_name('MarkdownWebpageTests.swift').read_text().replace('__WEBPAGE__', webpage)
with tempfile.TemporaryDirectory(prefix='document-markdown-images-') as directory:
    directory = Path(directory)
    dependency = json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit'))
    (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "DocumentMarkdownImages", platforms: [.macOS(.v10_13)], dependencies: [.package(path: ' + dependency + ')], targets: [.testTarget(name: "MarkdownImageTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])\n')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/MarkdownImageTests.swift').write_text(fixture)
    environment = dict(os.environ)
    environment.setdefault('CLANG_MODULE_CACHE_PATH', '/private/tmp/docs-markdown-clang-cache')
    environment.setdefault('SWIFT_MODULECACHE_PATH', '/private/tmp/docs-markdown-swift-cache')
    command = ['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4']
    if args.filter:
        command += ['--filter', args.filter]
    raise SystemExit(subprocess.run(command, env=environment).returncode)
