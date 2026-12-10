import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[3]
source = (ROOT / 'packages/GalleryUI/Sources/GalleryUI/MGalleryVideoItem.swift').read_text()
getter = 'public var dimensions: CGSize?' + source.split('public var dimensions: CGSize?', 1)[1].split('    private func requestDimensions', 1)[0]
method = 'func requestDimensions' + source.split('private func requestDimensions', 1)[1].split('    public override var notFittedSize', 1)[0]
program = Path(__file__).with_name('GalleryDimensionsTests.swift').read_text().replace('DIMENSIONS\n', getter, 1).replace('REQUEST_DIMENSIONS', method)
sizing = '    public override var notFittedSize' + source.split('    public override var notFittedSize', 1)[1].split('    public func hideControls', 1)[0]
program = program.replace('SIZING', sizing.replace('public override', 'public'))
extensions = (ROOT / 'packages/TGUIKit/Sources/Extensions.swift').read_text()
fitted = 'func fitted(_ size: CGSize)' + extensions.split('func fitted(_ size: CGSize)', 1)[1].split('    func fit(', 1)[0]
program = program.replace('FITTED', fitted)
input_source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedMediaInput.swift').read_text()
signature = 'func isolatedMediaThumbnail' + input_source.split('public func isolatedMediaThumbnail', 1)[1].split(' {', 1)[0]
stub_signature = 'func isolatedMediaThumbnail' + program.split('func isolatedMediaThumbnail', 1)[1].split(' {', 1)[0]
program = program.replace(stub_signature, signature, 1)
with tempfile.TemporaryDirectory(prefix='media-gallery-') as temporary:
    directory = Path(temporary)
    (directory / 'Tests').mkdir()
    (directory / 'Tests/Tests.swift').write_text(program)
    (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "GalleryTests", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "' + str(ROOT / 'submodules/telegram-ios/submodules/SSignalKit') + '")], targets: [.testTarget(name: "Tests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])\n')
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-p2-clang', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-p2-clang')
    subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4'], env=env, check=True)
    modules = directory / 'Typecheck'
    modules.mkdir()
    base = ['xcrun', 'swiftc', '-target', 'x86_64-apple-macos10.13', '-I', str(modules)]
    signal_sources = sorted((ROOT / 'submodules/telegram-ios/submodules/SSignalKit/SwiftSignalKit/Source').glob('*.swift'))
    subprocess.run(base + ['-emit-module', '-module-name', 'SwiftSignalKit', '-emit-module-path', str(modules / 'SwiftSignalKit.swiftmodule')] + list(map(str, signal_sources)), env=env, check=True)
    production = directory / 'Gallery.swift'
    production.write_text(program.split('final class GalleryDimensionsTests:', 1)[0].replace('import XCTest\n', ''))
    subprocess.run(base + ['-typecheck', str(production)], env=env, check=True)
