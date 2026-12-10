from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[3]
LAB = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeLab'


def generated():
    source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/LottiePlayer.swift').read_text()
    pieces = ['import Foundation\nimport AppKit\nimport CoreMedia\nimport CoreVideo\nimport Accelerate\nimport MediaDecodeXPC\n#if canImport(MediaLabBeta)\nimport MediaLabBeta\nimport Postbox\nimport Compression\n']
    for start, end in [
        ('private func canMakeDirectFrameImage', 'private final class RenderFpsLoops'),
        ('final class RenderedWebmFrame', 'final class RenderedLottieFrame'),
        ('private final class RendererState', 'public final class LottieSoundEffect'),
        ('public enum RenderFrameResult', 'private final class WebPRenderer'),
        ('private final class WebmExportRenderer', 'private final class LottieRenderer'),
    ]:
        pieces.append(source[source.index(start):source.index(end)])
    cache = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/LottieBufferCompressor.swift').read_text().split('private final class CacheRemovable', 1)[0]
    cache = cache.replace('        self.queue = data.queue\n        self.bufferSize = bufferSize', '        self.queue = data.queue\n        self.bufferSize = bufferSize\n        if self.isFinished { _ = MediaLabWebMRuntime.finishedCaches.modify { $0 + 1 } }')
    pieces.append('\n'.join(line for line in cache.splitlines() if not line.startswith('import ')))
    pieces.append((ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/LottieFrameCodec.swift').read_text())
    pieces.append(source[source.index('private let lottieInitializationQueue:'):source.index('public enum LottiePlayerState')])
    initialization = source.split('    private func startInitialization() {', 1)[1].split('        if Thread.isMainThread,', 1)[0]
    initialization = '\n        if self.animation.type == .webm {' + initialization.split('        if self.animation.type == .webm {', 1)[1]
    for name in ['IsolatedVideoSource.swift', 'IsolatedWebmPixels.swift']:
        text = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer' / name).read_text()
        pieces.append('\n'.join(line for line in text.splitlines() if not line.startswith('import ')))
    step = source[source.index('            while let atomic = stateValue'):source.index('            framesLock.unlock()', source.index('            while let atomic = stateValue'))]
    step = step.replace('                let frame: RenderFrameResult =', '                let renderStarted = mediaLabNow()\n                let frame: RenderFrameResult =')
    step = step.replace('                var currentFrame = input.frame', '                if input.frame > input.state.startFrame, case .value = frame { renderSteps.append(mediaLabNow() - renderStarted) }\n                var currentFrame = input.frame')
    step = step.replace('                if !proceed {', '                if input.state.currentFrame == input.state.startFrame, wrappedWithoutFrame { ended = true; break }\n                if !proceed {')
    support = Path(__file__).with_name('webm-renderer-support.swift').read_text()
    pieces.append(support.replace('PRODUCTION_REFILL', step).replace('PRODUCTION_INITIALIZATION', initialization))
    pieces.append('#else\nfunc mediaLabWebMPlayback(client: MediaDecodeClient?, path: String, videoCount: Int, emoji: Bool) -> [String: Any] { ["scheduled": false, "error": "Pinned beta renderer missing"] }\n#endif\n')
    result = '\n'.join(pieces).replace('final class RenderedWebmFrame :', 'private final class RenderedWebmFrame :')
    return '\n'.join(line.rstrip() for line in result.splitlines()) + '\n'


if __name__ == '__main__':
    path = LAB / 'WebMProduction.swift'
    expected = generated()
    if sys.argv[1:] == ['--check']:
        if not path.exists() or path.read_text() != expected:
            raise SystemExit('WebM lab renderer differs from production; run prepare_renderer.py')
    elif not sys.argv[1:]:
        path.write_text(expected)
    else:
        raise SystemExit('Usage: prepare_renderer.py [--check]')
