from pathlib import Path
import os
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]
SOURCES = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC'


def extract(source, start, end):
    return start + source.split(start, 1)[1].split(end, 1)[0]


class ClientOpenTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        client = (SOURCES / 'MediaDecodeClient.swift').read_text()
        protocol = (SOURCES / 'MediaDecodeProtocol.swift').read_text()
        program = Path(__file__).with_name('client-open-support.swift').read_text()
        replacements = {
            'WIRE_TYPES': extract(protocol, 'public enum MediaDecodeWire {', 'public struct MediaDecodeVideoFrame {'),
            'AUDIO_FRAME': extract(protocol, 'public struct MediaDecodeAudioFrame {', 'public enum MediaDecodeOutput {'),
            'LIMITS': extract(protocol, '    public static let missingTrack:', '    public static let watchdog:'),
            'AUDIO_BUFFER': (SOURCES / 'MediaDecodeAudioBatch.swift').read_text(),
            'OPEN_REPLY': extract(client, 'enum MediaDecodeOpenReply {', 'enum MediaDecodeInput {'),
            'OPERATION': extract(client, 'final class MediaDecodeOperation {', 'enum MediaDecodeOpenReply {'),
            'OPEN_METHOD': extract(client, '    private func openPrepared(', '    private func receiveInitialVideo('),
            'AUDIO_METHOD': extract(client, '    private func receiveInitialAudio(', '    fileprivate func read('),
            'RECOVERY_METHODS': extract(client, '    private func reopen(', '    fileprivate func setStateHandler('),
        }
        for marker, source in replacements.items():
            program = program.replace(marker, source)
        cls.scratch = tempfile.TemporaryDirectory(prefix='media-client-open-')
        path = Path(cls.scratch.name)
        (path / 'main.swift').write_text(program)
        cls.binary = path / 'test'
        built = subprocess.run(['swiftc', '-O', str(path / 'main.swift'), '-o', str(cls.binary)], env=dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache'), capture_output=True, text=True)
        if built.returncode:
            cls.scratch.cleanup()
            raise AssertionError(built.stderr)

    @classmethod
    def tearDownClass(cls):
        cls.scratch.cleanup()

    def check(self, scenario, rate=30):
        result = subprocess.run([str(self.binary), scenario, str(rate)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr[-3000:])

    def test_video_open_does_not_treat_fps_as_audio_bytes(self):
        for rate in [0, 7.5, 29.97, 30]:
            with self.subTest(rate=rate):
                self.check('video-open', rate)

    def test_video_reopen_does_not_treat_fps_as_audio_bytes(self):
        for rate in [0, 7.5, 29.97, 30]:
            with self.subTest(rate=rate):
                self.check('video-reopen', rate)

    def test_video_reopen_still_restores_resume_position(self):
        self.check('video-seek')

    def test_video_reopen_rejects_changed_fps(self):
        self.check('video-changed')

    def test_video_open_rejects_invalid_fps(self):
        for rate in [-1, 1001, 'nan', 'inf']:
            with self.subTest(rate=rate):
                self.check('video-invalid', rate)

    def test_audio_open_and_reopen_keep_initial_packet(self):
        for scenario in ['audio-open', 'audio-reopen']:
            with self.subTest(scenario=scenario):
                self.check(scenario)

    def test_audio_reopen_discards_initial_packet_after_seek(self):
        self.check('audio-seek')

    def test_audio_open_and_reopen_reject_invalid_initial_packet(self):
        for scenario in ['audio-invalid-open', 'audio-invalid-reopen']:
            with self.subTest(scenario=scenario):
                self.check(scenario)


if __name__ == '__main__':
    unittest.main()
