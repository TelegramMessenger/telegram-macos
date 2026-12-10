from pathlib import Path
import os
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]


class WebMFrameRateTests(unittest.TestCase):
    def test_playback_uses_stream_rate_truncated_like_beta(self):
        source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedVideoSource.swift').read_text()
        expression = source.split('self.framerate = ', 1)[1].split('\n', 1)[0]
        program = '''import Foundation
struct Info { let frameRate: Double }
struct Stream { let info: Info }
struct Duration { let seconds: Double }
struct Frame { let duration: Duration }
for (rate, seconds) in [(7.5, 0.133), (29.97, 0.033), (24.0, 0.2), (30.0, 0.033)] {
    let stream = Stream(info: Info(frameRate: rate))
    let first = Frame(duration: Duration(seconds: seconds))
    let info = stream.info
    let actual = EXPRESSION
    precondition(actual == Int(rate), "Playback rate must match beta: \\(rate) became \\(actual)")
    _ = (first, info)
}
'''.replace('EXPRESSION', expression)
        with tempfile.TemporaryDirectory(prefix='webm-fps-') as directory:
            path = Path(directory)
            (path / 'main.swift').write_text(program)
            built = subprocess.run(['swiftc', str(path / 'main.swift'), '-o', str(path / 'test')], env=dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache'), capture_output=True, text=True)
            self.assertEqual(built.returncode, 0, built.stderr)
            result = subprocess.run([str(path / 'test')], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr[-2000:])


if __name__ == '__main__':
    unittest.main()
