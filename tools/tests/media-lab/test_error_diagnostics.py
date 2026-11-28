from pathlib import Path
import os
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]


class ErrorDiagnosticsTests(unittest.TestCase):
    def test_errors_remain_named_without_reflection(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeProtocol.swift').read_text()
        error = 'public enum MediaDecodeError' + source.split('public enum MediaDecodeError', 1)[1].split('public struct MediaDecodeVideoFrame', 1)[0]
        cases = ['unavailable', 'rejected', 'interrupted', 'poisoned', 'invalidReply', 'busy', 'closed', 'missingTrack']
        program = error + '\nfunc checkBoxed(_ error: Error, _ name: String) { precondition(String(describing: error) == name) }\n' + '\n'.join(f'precondition(String(describing: MediaDecodeError.{case}) == "{case}", "Missing stable decoder error name")' for case in cases)
        program += "\n" + "\n".join(f'checkBoxed(MediaDecodeError.{case}, "{case}")' for case in cases)
        with tempfile.TemporaryDirectory(prefix='media-error-diagnostics-') as directory:
            path = Path(directory)
            (path / 'main.swift').write_text(program)
            result = subprocess.run(['swiftc', '-O', '-Xfrontend', '-disable-reflection-metadata', '-Xfrontend', '-disable-reflection-names', str(path / 'main.swift'), '-o', str(path / 'test')], env=dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache'), capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            result = subprocess.run([str(path / 'test')], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_scheduled_errors_identify_track_operation_and_progress(self):
        lab = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeLab'
        self.assertIn('errors.append("track=\\(track) audio=\\(isAudio): \\(error)")', (lab / 'Playback.swift').read_text())
        decode = (lab / 'main.swift').read_text().split('func isolatedDecode(', 1)[1].split('func audiovisual(', 1)[0]
        self.assertIn('stage = "read"', decode)
        self.assertIn('after \\(result.outputs) outputs: \\(error)', decode)


if __name__ == '__main__':
    unittest.main()
