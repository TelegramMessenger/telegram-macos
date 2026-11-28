import os
from pathlib import Path
import subprocess
import tempfile
import unittest


class TeardownTests(unittest.TestCase):
    def test_local_round_preview_uses_the_corrected_teardown_fixture(self):
        runner = Path(__file__).parents[1] / 'media-production/run-local-round-preview.py'
        source = runner.read_text().split('start = fixture.index(', 1)[0]
        captured = {}
        exec(compile(source, str(runner), 'exec'), {'__file__': str(runner)}, captured)
        fixture = captured['fixture']
        teardown = fixture.split('    override func tearDown() {', 1)[1].split('    func data(', 1)[0]
        self.assertIn('waitForCancellation()', teardown)
        self.assertNotIn('cancelReading()', teardown)

    def test_harness_waits_for_player_cancellation_without_a_second_cancel(self):
        source = Path(__file__).with_name('RendererTests.swift').read_text()
        teardown = source.split('    override func tearDown() {', 1)[1].split('    func data(', 1)[0]
        program = '''import Foundation
import CoreFoundation
func XCTAssertTrue(_ value: Bool, _ message: String = "") { precondition(value, message) }
let sampleBufferQueue = DispatchQueue(label: "samples")
var rejectTimebaseCreation = false
class Parent { func tearDown() {} }
final class ControlledAssetReader {
    static var rejectStart = false
    private let condition = NSCondition()
    private(set) var cancels = 0
    func cancelReading() {
        condition.lock(); cancels += 1; condition.broadcast(); condition.unlock()
    }
    func waitForCancellation() -> Bool {
        condition.lock(); defer { condition.unlock() }
        let deadline = Date().addingTimeInterval(5)
        while cancels == 0 { if !condition.wait(until: deadline) { return false } }
        return true
    }
}
final class Layer {
    var controlTimebase: Int? = nil
    func stopRequestingMediaData() {}
}
final class Harness: Parent {
    var layers: [Layer] = []
    var timers: [CFRunLoopTimer] = []
    var readers: [ControlledAssetReader] = []
    override func tearDown() { TEARDOWN
}
let reader = ControlledAssetReader()
let harness = Harness()
harness.readers = [reader]
let done = DispatchGroup()
done.enter()
DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { reader.cancelReading(); done.leave() }
harness.tearDown()
precondition(done.wait(timeout: .now() + 5) == .success, "Player cancellation did not complete")
precondition(reader.cancels == 1, "Harness duplicated player cancellation")
'''.replace('TEARDOWN', teardown)
        with tempfile.TemporaryDirectory(prefix='gif-teardown-') as directory:
            directory = Path(directory)
            (directory / 'main.swift').write_text(program)
            result = subprocess.run(['swiftc', str(directory / 'main.swift'), '-o', str(directory / 'test')], env=dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache'), capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            result = subprocess.run([str(directory / 'test')], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == '__main__':
    unittest.main()
