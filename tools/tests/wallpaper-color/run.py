from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/WallpaperCache.swift').read_text()
helpers = source[source.index('public func imageWithEightBitChannels'):source.index('public func imageChannelDepth')]
rewrite = source[source.index('@discardableResult\npublic func rewritePNG'):source.index('@discardableResult\npublic func migrate')]
load = source[source.index('        let image = MediaBoxContent.read(path: out)'):source.index('        var outDark')]
dark = source[source.index('            let intense = CGFloat'):source.index('        // Only gift wallpapers')]
dark = dark[:dark.rfind('        }')]
fixture = Path(__file__).with_name('WallpaperColorTests.swift').read_text().replace('__HELPERS__', helpers).replace('__REWRITE__', rewrite).replace('__LOAD__', load).replace('__DARK__', dark)
with tempfile.TemporaryDirectory(prefix='wallpaper-color-') as scratch:
    scratch = Path(scratch)
    (scratch / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "WallpaperColor", platforms: [.macOS(.v10_13)], targets: [.testTarget(name: "WallpaperColorTests", path: "Tests")])\n')
    (scratch / 'Tests').mkdir()
    (scratch / 'Tests/WallpaperColorTests.swift').write_text(fixture)
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(scratch / 'modules'), SWIFTPM_MODULECACHE_OVERRIDE=str(scratch / 'modules'))
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(scratch), '--disable-sandbox', '-c', 'release', '-debug-info-format', 'none'], env=env).returncode)
