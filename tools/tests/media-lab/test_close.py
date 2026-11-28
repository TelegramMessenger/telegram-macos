from pathlib import Path
import os
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]


class CloseTests(unittest.TestCase):
    def test_client_duplicate_close_keeps_attribution_until_acknowledged(self):
        path = Path(os.environ.get('MEDIA_CLOSE_CLIENT_SOURCE', ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeClient.swift'))
        source = path.read_text()
        close = source.split('    fileprivate func close(_ token:', 1)[1].split('    private func remove(', 1)[0]
        program = r"""
import Foundation
final class Queue {
    func async(_ body: @escaping () -> Void) { body() }
    func asyncAfter(deadline: DispatchTime, execute: @escaping () -> Void) {}
}
enum Failure { case closed, interrupted }
final class Lifecycle { func close(_ error: Failure) {} }
final class Buffer { func close() {} }
final class Entry {
    var closing = false
    var openingRemote = false
    var closingRemote = false
    var pendingAction: (() -> Void)?
    let lifecycle = Lifecycle()
    var initialVideo: Int?
    let bufferedAudio = Buffer()
    var stateHandler: (() -> Void)?
    var id: Int64 = 1
    var recovering = false
    var marker = 1
    let payload = "culprit"
}
final class Remote {
    var replies: [() -> Void] = []
    func close(_ id: Int64, reply: @escaping () -> Void) { replies.append(reply) }
}
final class Client {
    let queue = Queue()
    var entries: [UUID: Entry] = [:]
    var ready = true
    var generation = 1
    var timeout = 10.0
    let remote = Remote()
    func proxy() -> Remote? { remote }
    func remove(_ token: UUID, recycleRing: Bool = false) { entries.removeValue(forKey: token) }
    func disconnect(_ generation: Int, error: Failure) {}
    func close(_ token:""" + close + r"""
}
let client = Client()
let token = UUID()
let entry = Entry()
client.entries[token] = entry
client.close(token)
client.close(token)
client.close(token)
precondition(client.remote.replies.count == 1, "Duplicate close sent another remote request")
precondition(client.entries[token] === entry)
entry.marker = 2
precondition(client.entries[token]?.payload == "culprit" && client.entries[token]?.marker == 2)
client.remote.replies.removeFirst()()
precondition(client.entries.isEmpty)
client.close(token)
precondition(client.remote.replies.isEmpty)
"""
        self.run_swift(program)

    def run_swift(self, program):
        with tempfile.TemporaryDirectory(prefix='media-close-') as directory:
            path = Path(directory)
            (path / 'main.swift').write_text(program)
            env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache')
            subprocess.run(['swiftc', str(path / 'main.swift'), '-o', str(path / 'test')], env=env, check=True, capture_output=True)
            result = subprocess.run([str(path / 'test')], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_duplicate_close_waits_for_native_teardown(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeService.swift').read_text()
        close = source.split('    func close(_ id:', 1)[1].split('    private func destroy(', 1)[0]
        entry = source.split('    private func entry(_ id:', 1)[1].split('    func invalidate()', 1)[0]
        program = '''
import Foundation
final class Lane {
    var work: [() -> Void] = []
    func cleanup(_ body: @escaping () -> Void) { work.append(body) }
    func drain() { while !work.isEmpty { work.removeFirst()() } }
}
final class Entry {
    let lane = Lane()
    var closing = false
    var destroyed = false
    func cancelInput() {}
}
final class Session {
    let lock = NSLock()
    var invalidated = false
    var entries: [Int64: Entry] = [:]
    func destroy(_ entry: Entry) { entry.destroyed = true }
    private func entry(_ id:''' + entry + '''
    func close(_ id:''' + close + '''
}
let session = Session()
let old = Entry()
session.entries[1] = old
var replies = 0
for _ in 0..<3 {
    session.close(1) {
        precondition(old.destroyed, "Close acknowledged before native teardown")
        replies += 1
    }
}
precondition(replies == 0, "Duplicate close released a live attribution slot")
precondition(session.entries[1] === old, "Native culprit lost before teardown")
old.lane.drain()
precondition(replies == 3 && session.entries.isEmpty)
session.close(1) { replies += 1 }
precondition(replies == 4)
'''
        self.run_swift(program)


if __name__ == '__main__':
    unittest.main()
