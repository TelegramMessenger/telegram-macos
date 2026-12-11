from pathlib import Path
import os
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]


def production_initialization():
    source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/LottiePlayer.swift').read_text()
    body = source.split('    private func startInitialization() {', 1)[1].split('        if Thread.isMainThread,', 1)[0]
    return '        if self.animation.type == .webm {' + body.split('        if self.animation.type == .webm {', 1)[1]


class WebMInitializationTests(unittest.TestCase):
    def test_cache_preparation_never_blocks_main_or_animation_queue(self):
        media = ROOT / 'packages/LottiePlayer/Sources/LottiePlayer'
        cache = (media / 'LottieBufferCompressor.swift').read_text().split('private final class CacheRemovable', 1)[0]
        cache = '\n'.join(line for line in cache.splitlines() if not line.startswith('import '))
        codec = (media / 'LottieFrameCodec.swift').read_text()
        support = Path(__file__).with_name('webm-initialization-support.swift').read_text()
        source = (media / 'LottiePlayer.swift').read_text()
        renderer = source.split('private final class WebmRenderer : RenderContainer {', 1)[1].split('    private func reachedEnd(', 1)[0]
        fps = source.split('private final class WebmRenderer : RenderContainer {', 1)[1].split('    var fps: Int {', 1)[1].split('    var mainFps:', 1)[0]
        play = source.split('    private func play(_ player: RenderContainer) {', 1)[1].split('        switch self.animation.playPolicy', 1)[0]
        finish = source.split('private final class WebmRenderer : RenderContainer {', 1)[1].split('    func markFinished() {', 1)[1].split('    func setColor(', 1)[0]
        support = support.replace('PRODUCTION_RENDERER', renderer + '    var fps: Int {' + fps + '    func markFinished() {' + finish)
        support = support.replace('PRODUCTION_PLAY', play)
        support = support.replace('PRODUCTION_INITIALIZATION', production_initialization())
        with tempfile.TemporaryDirectory(prefix='webm-cache-init-') as directory:
            path = Path(directory)
            (path / 'main.swift').write_text('import AppKit\nimport Compression\n' + codec + '\n' + cache + '\n' + support)
            built = subprocess.run(['swiftc', str(path / 'main.swift'), '-o', str(path / 'test')], env=dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache'), capture_output=True, text=True)
            self.assertEqual(built.returncode, 0, built.stderr)
            result = subprocess.run([str(path / 'test')], capture_output=True, text=True, timeout=15)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr[-2000:])

    def test_signed_lab_uses_real_cache_preparation(self):
        generated = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeLab/WebMProduction.swift').read_text()
        self.assertIn('NSKeyedUnarchiver.unarchiveObject', generated)
        self.assertNotIn('fileSupplyment: nil', generated)
        self.assertIn('cache_state', generated)


if __name__ == '__main__':
    unittest.main()
