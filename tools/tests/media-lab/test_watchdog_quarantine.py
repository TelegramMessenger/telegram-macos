import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]


class WatchdogQuarantineTests(unittest.TestCase):
    def test_identified_playback_watchdog_is_durable_poison(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeClient.swift').read_text()
        disconnect = source.split('private func disconnect(', 1)[1].split('private func attribute(', 1)[0]
        decision = disconnect.split('let terminal = ', 1)[1].split('\n', 1)[0]
        self.assertIn('if terminal { attribute(entry) }', disconnect)
        self.assertIn('terminal ? .poisoned : error', disconnect)
        policy = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeFailurePolicy.swift'
        program = '''import Foundation
struct Entry { let firstFrame: Bool }
let journal = URL(fileURLWithPath: CommandLine.arguments[1])
for firstFrame in [false, true] {
    let entry = Entry(firstFrame: firstFrame)
    for marker: UInt32 in [0, 1, 2, 3] {
        let terminal = DECISION
        precondition(terminal == (marker == 2 || marker == 3), "Identified playback watchdog was retried")
        let key = String(repeating: String(marker), count: 64)
        var policy = MediaDecodeFailurePolicy(poisonFile: journal)
        if terminal { policy.record(key: key, marker: marker) }
        precondition(policy.contains(key) == terminal)
        precondition(MediaDecodeFailurePolicy(poisonFile: journal).contains(key) == terminal)
    }
}
'''.replace('DECISION', decision)
        with tempfile.TemporaryDirectory(prefix='media-watchdog-quarantine-') as directory:
            directory = Path(directory)
            main = directory / 'main.swift'
            main.write_text(program)
            binary = directory / 'test'
            environment = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(directory / 'cache'))
            subprocess.run(['xcrun', 'swiftc', str(policy), str(main), '-o', str(binary)], env=environment, check=True)
            result = subprocess.run([str(binary), str(directory / 'journal')], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr[-2000:])


if __name__ == '__main__':
    unittest.main()
