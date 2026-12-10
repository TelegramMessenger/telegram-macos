import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/SoftwareVideoPlayer/Sources/SoftwareVideoPlayer/SoftwareVideoLayerFrameManager.swift').read_text()
if 'IsolatedVideoSource' not in source:
    from beta_scope import verify_beta
    verify_beta('packages/TelegramMedia/Sources/SoftwareVideoLayerFrameManager.swift')
    raise SystemExit(0)
poll = source[source.index('    private var polling = false'):]
video = (root / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedVideoSource.swift').read_text()
read = video[video.index('    public func readFrame('):video.index('\npublic func isolatedMediaTrackFrame')]
fixture = '''import Foundation
import CoreMedia
import CoreGraphics
final class Atomic<T> {
    var value: T
    init(value: T) { self.value = value }
    func with<R>(_ body: (T) -> R) -> R { body(value) }
    func swap(_ next: T) -> T { let old = value; value = next; return old }
}
struct MediaTrackFrame { let position: CMTime; let duration: CMTime }
struct MediaDecodeVideoFrame { let pts: CMTime; let duration: CMTime }
enum MediaDecodePrefetched<T> { case value(T), waiting, end, failed }
func isolatedMediaTrackFrame(_ frame: MediaDecodeVideoFrame, offset: CMTime) -> MediaTrackFrame? { MediaTrackFrame(position: frame.pts + offset, duration: frame.duration) }
final class IsolatedVideoSource {
    struct Info { let rotationRadians = 0.0; let sampleAspectRatio = 1.0 }
    let info = Info()
    var reads = 0
    var next: MediaDecodePrefetched<MediaDecodeVideoFrame> = .failed
    func takeFrame() -> MediaDecodePrefetched<MediaDecodeVideoFrame> { reads += 1; return next }
'''
support = '''
final class ApplyQueue {
    let queue = DispatchQueue.main
    func async(_ body: @escaping () -> Void) { queue.async(execute: body) }
}
let applyQueue = ApplyQueue()
var scheduled = 0
func delay(_ seconds: Double, onQueue queue: DispatchQueue, closure: @escaping () -> Void) { scheduled += 1; queue.asyncAfter(deadline: .now() + seconds, execute: closure) }
struct TaskState { let cancelled = Atomic(value: false) }
final class ThreadPoolTask {
    let body: (TaskState) -> Void
    init(_ body: @escaping (TaskState) -> Void) { self.body = body }
}
final class WorkQueue {
    static var hold = false
    static var pending: [ThreadPoolTask] = []
    func addTask(_ task: ThreadPoolTask) {
        if Self.hold { Self.pending.append(task) } else { task.body(TaskState()) }
    }
}
final class Display { var clears = 0; func flushAndRemoveImage() { clears += 1 } }
final class Holder { let layer = Display() }
final class Manager {
    var source: Atomic<IsolatedVideoSource?>
    var frames: [MediaTrackFrame] = []
    var minPts: CMTime?
    var maxPts: CMTime?
    var baseTimestamp: Double?
    var sourceGeneration = 0
    var rotationAngle: CGFloat = 0
    var aspect: CGFloat = 1
    let queue = WorkQueue()
    let layerHolder = Holder()
    init(_ source: IsolatedVideoSource) { self.source = Atomic(value: source) }
    func run() { poll() }
'''
program = '''
func require(_ value: Bool, _ message: String) { if !value { fputs("FAIL: \\(message)\\n", stderr); exit(1) } }
func drain() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.025)) }
let failed = IsolatedVideoSource()
let manager = Manager(failed)
manager.run()
drain()
require(failed.reads == 1, "terminal failure must not poll again")
require(manager.source.value == nil, "terminal failure must release source")
require(manager.layerHolder.layer.clears == 1, "terminal failure must show placeholder")
require(scheduled == 0, "terminal failure must not schedule timer")
let waiting = IsolatedVideoSource()
waiting.next = .waiting
let pending = Manager(waiting)
pending.run()
drain()
require(waiting.reads > 1 && pending.source.value != nil, "temporary waiting must continue")
pending.source.value = nil
drain()
let looping = IsolatedVideoSource()
looping.next = .end
let loop = Manager(looping)
loop.run()
drain()
require(looping.reads > 1 && loop.source.value != nil, "EOF must remain loopable")
loop.source.value = nil
drain()
let replaced = IsolatedVideoSource()
let replacement = IsolatedVideoSource()
replacement.next = .waiting
let replacing = Manager(replaced)
WorkQueue.hold = true
replacing.run()
replacing.sourceGeneration += 1
replacing.source.value = replacement
WorkQueue.hold = false
WorkQueue.pending.removeFirst().body(TaskState())
require(replaced.reads == 1 && replacement.reads == 0, "queued reads must retain the source they were scheduled for")
drain()
require(replacing.source.value === replacement && replacing.layerHolder.layer.clears == 0, "stale failure must not clear replacement")
replacing.source.value = nil
drain()
print("8 terminal video transition checks passed")
'''
with tempfile.TemporaryDirectory(prefix='media-terminal-video-') as directory:
    path = Path(directory)
    (path / 'main.swift').write_text(fixture + read + support + poll + program)
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache')
    subprocess.run(['xcrun', 'swiftc', str(path / 'main.swift'), '-o', str(path / 'tests')], env=env, check=True)
    raise SystemExit(subprocess.run([str(path / 'tests')]).returncode)
