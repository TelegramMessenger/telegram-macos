import os
from pathlib import Path
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
with tempfile.TemporaryDirectory(prefix='media-webm-pixels-') as directory:
    directory = Path(directory).resolve()
    (directory / 'Tests').mkdir()
    (directory / 'Yuv/Public/YuvConversion').mkdir(parents=True)
    media = root / 'submodules/telegram-ios'
    pin = subprocess.check_output(['git', '-C', str(root), 'ls-tree', '8c4109ea0', 'submodules/telegram-ios'], text=True).split()[2]
    for source, target in [('Sources/YUV.m', 'Yuv/YUV.m'), ('PublicHeaders/YuvConversion/YUV.h', 'Yuv/Public/YuvConversion/YUV.h')]:
        data = subprocess.check_output(['git', '-C', str(media), 'show', f'{pin}:submodules/YuvConversion/{source}'])
        (directory / target).write_bytes(data)
    package = root / 'packages/MediaDecodeXPC'
    (directory / 'Package.swift').write_text(f'// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "WebmPixels", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "{package}")], targets: [.target(name: "YuvConversion", path: "Yuv", publicHeadersPath: "Public", cSettings: [.headerSearchPath("Public")]), .testTarget(name: "Tests", dependencies: ["YuvConversion", .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC")], path: "Tests", linkerSettings: [.linkedFramework("Accelerate")])])\n')
    shutil.copyfile(Path(__file__).with_name('WebmPixelsTests.swift'), directory / 'Tests/Tests.swift')
    shutil.copyfile(root / 'packages/MediaDecodeXPC/Sources/MediaDecodeLab/Measurements.swift', directory / 'Tests/Measurements.swift')
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/private/tmp/media-webm-clang', SWIFTPM_MODULECACHE_OVERRIDE='/private/tmp/media-webm-clang')
    raise SystemExit(subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(directory), '--disable-sandbox', '-c', 'release', '--jobs', '4'], env=env).returncode)
