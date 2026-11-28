from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
core_pin = subprocess.check_output(['git', '-C', str(root), 'rev-parse', 'HEAD:submodules/telegram-ios'], text=True).strip()
sources = root / 'submodules/telegram-ios/submodules/MediaPlayer/Sources'
with tempfile.TemporaryDirectory(prefix='media-decoded-buffer-') as temporary:
    path = Path(temporary)
    (path / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "DecodedBuffer", platforms: [.macOS(.v10_15)], targets: [.testTarget(name: "DecodedBufferTests", path: "Tests")])\n')
    (path / 'Tests').mkdir()
    for name in ['MediaTrackFrame.swift', 'MediaTrackFrameBuffer.swift', 'MediaTrackFrameDecoder.swift']:
        (path / 'Tests' / name).write_text(subprocess.check_output(['git', '-C', str(root / 'submodules/telegram-ios'), 'show', core_pin + ':submodules/MediaPlayer/Sources/' + name], text=True).replace('import SwiftSignalKit\n', ''))
    local = (root / 'packages/TelegramMedia/Sources/IsolatedMediaFrameBuffer.swift').read_text().replace('import TelegramMediaPlayer\n', '').replace('import SwiftSignalKit\n', '')
    local = local.replace('    func seek(timestamp: Double) -> Signal<QueueLocalObject<DecodedMediaFrameSourceSeekResult>, MediaFrameSourceSeekError>\n', '')
    (path / 'Tests/IsolatedMediaFrameBuffer.swift').write_text(local)
    (path / 'Tests/DecodedBufferTests.swift').write_text(Path(__file__).with_name('DecodedBufferTests.swift').read_text())
    raise SystemExit(subprocess.run(['swift', 'test', '--build-system', 'native', '--disable-sandbox', '--package-path', str(path)], env=__import__('os').environ).returncode)
