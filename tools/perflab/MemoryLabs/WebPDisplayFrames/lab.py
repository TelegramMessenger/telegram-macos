import argparse
from pathlib import Path
import plistlib
import shutil
import subprocess

lab = Path(__file__).resolve().parent
repo = lab.parents[3]


def section(source, begin, end):
    start = source.index(begin)
    return source[start:source.index(end, start)]


def build(directory):
    directory.mkdir(parents=True, exist_ok=True)
    player = (repo / 'packages/LottiePlayer/Sources/LottiePlayer/LottiePlayer.swift').read_text()
    extension = (repo / 'packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift').read_text()
    drawing = (repo / 'packages/LoomNative/Sources/LoomNative/Graphics/DrawingContext.swift').read_text()
    renderer = section(player, 'public enum RenderFrameResult', 'private final class WebmExportRenderer')
    output = '            return RenderedWebpFrame('
    if renderer.count(output) != 1:
        raise ValueError('WebP renderer return missing')
    renderer = renderer.replace(output, '            observedSources.append(WeakSource(webpFrame.image))\n' + output)
    probe = (lab / 'main.swift').read_text()
    main = probe.index('\nDispatchQueue.global(')
    pieces = [probe[:main], section(player, 'public protocol RenderedFrame', 'private let loops = '),
              section(player, 'private final class RendererState', 'public final class LottieSoundEffect'),
              renderer,
              'extension NSImage {\n' + section(extension, '    var _cgImage: CGImage?', '    var jpegCGImage:') + '}',
              section(drawing, 'public func bitmapRowBytes(', '\n}') + '\n}', probe[main:]]
    sources = directory / 'Sources'
    sources.mkdir(exist_ok=True)
    (sources / 'main.swift').write_text('\n'.join(pieces))
    targets = ['ImageDecodeXPC', 'ColorPalette', 'IdentifiedEquatable']
    dependencies = ', '.join(f'.package(path: "{repo / "packages" / name}")' for name in targets)
    products = ', '.join(f'.product(name: "{name}", package: "{name}")' for name in targets)
    server = directory / 'Service'
    server.mkdir(exist_ok=True)
    shutil.copyfile(repo / 'tools/tests/image-service-lab/pkg/Sources/Service/main.swift', server / 'main.swift')
    manifest = ('// swift-tools-version:5.9\nimport PackageDescription\n'
                f'let package = Package(name: "WebPDisplay", platforms: [.macOS(.v10_13)], dependencies: [{dependencies}], '
                f'targets: [.executableTarget(name: "WebPDisplay", dependencies: [{products}], path: "Sources"), '
                '.executableTarget(name: "Service", dependencies: [.product(name: "ImageDecodeServer", package: "ImageDecodeXPC")], path: "Service")])\n')
    (directory / 'Package.swift').write_text(manifest)
    subprocess.run(['swift', 'build', '-c', 'release', '--jobs', '3', '--package-path', directory], check=True)
    app = directory / 'WebPDisplay.app'
    service = app / 'Contents/XPCServices/WebPDisplayService.xpc'
    identifier = 'org.telegram.lab.WebPDisplay'
    for bundle, executable, suffix in [(app, 'WebPDisplay', ''), (service, 'Service', '.Service')]:
        macos = bundle / 'Contents/MacOS'
        macos.mkdir(parents=True, exist_ok=True)
        shutil.copy2(directory / '.build/release' / executable, macos / executable)
        metadata = dict(CFBundleIdentifier=identifier + suffix, CFBundleName=executable, CFBundleExecutable=executable,
                        CFBundlePackageType='XPC!' if suffix else 'APPL', CFBundleVersion='1', LSMinimumSystemVersion='10.13')
        if suffix:
            metadata['XPCService'] = dict(ProcessType='Interactive', ServiceType='Application')
        else:
            metadata['NSPrincipalClass'] = 'NSApplication'
        (bundle / 'Contents/Info.plist').write_bytes(plistlib.dumps(metadata))
    sign = ['codesign', '-f', '--timestamp=none', '--options', 'runtime', '-s', '-']
    subprocess.run(sign + ['--entitlements', repo / 'Telegram-Mac/ImageDecodeService/ImageDecodeService.entitlements', service], check=True)
    subprocess.run(sign + [app], check=True)


def fixtures(directory):
    assets = repo / 'submodules/telegram-ios'
    sticker = (assets / 'Telegram/WatchApp/Assets/SampleStickers/sticker_raster.webp').read_bytes()
    small = (assets / 'third-party/webp/libwebp/examples/test.webp').read_bytes()
    assert sticker[12:16] == b'VP8X' and small[12:16] == b'VP8 '
    directory.mkdir(parents=True, exist_ok=True)
    (directory / 'still.webp').write_bytes(sticker)

    def chunk(name, content):
        return name + len(content).to_bytes(4, 'little') + content + b'\0' * (len(content) % 2)

    dimensions = sticker[24:30]
    parts = [b'WEBP', chunk(b'VP8X', bytes([18, 0, 0, 0]) + dimensions), chunk(b'ANIM', bytes(6))]
    for frame in range(64):
        if frame % 2 == 0:
            header = bytes(6) + dimensions
            content = sticker[30:]
        else:
            offset = frame % 32
            header = offset.to_bytes(3, 'little') * 2 + (127).to_bytes(3, 'little') * 2
            content = small[12:]
        duration = (40 + 10 * (frame % 5)).to_bytes(3, 'little')
        parts.append(chunk(b'ANMF', header + duration + bytes([2]) + content))
    animated = b'RIFF' + sum(map(len, parts)).to_bytes(4, 'little') + b''.join(parts)
    assert len(animated) > 512 * 1024
    (directory / 'animated.webp').write_bytes(animated)


actions = argparse.ArgumentParser()
actions.add_argument('action', choices=['build', 'fixtures'])
actions.add_argument('directory', type=Path)
args = actions.parse_args()
if args.action == 'build':
    build(args.directory.resolve())
else:
    fixtures(args.directory.resolve())
