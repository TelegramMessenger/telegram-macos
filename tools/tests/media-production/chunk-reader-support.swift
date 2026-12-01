import Foundation
import CoreMedia

final class Queue {
    var timers: [() -> Void] = []
    func async(_ action: @escaping () -> Void) { action() }
    func after(_ delay: Double, _ action: @escaping () -> Void) { timers.append(action) }
    func advance() { let pending = timers; timers.removeAll(); pending.forEach { $0() } }
}
enum MediaDecodeError: Error { case busy, interrupted, unavailable, poisoned, rejected, missingTrack, closed, invalidReply }
enum MediaDecodeStreamState { case ready, recovering, failed(MediaDecodeError) }
struct MediaDecodeInfo { var rotationRadians = 1.0 }
struct Frame { var sampleBuffer: CMSampleBuffer }
enum MediaDecodeOutput { case video(Frame), audio(Frame) }
func isolatedMediaTrackFrame(_ frame: Frame) -> Frame? { frame }
func isolatedMediaAudioTrackFrame(_ frame: Frame, reset: Bool) -> Frame? { frame }
enum MediaDataReaderReadSampleBufferResult { case frame(CMSampleBuffer), waitingForMoreData, endOfStream, error }
protocol MediaDataReader {}
final class MediaDecodeStream {
    var info = MediaDecodeInfo()
    var handler: ((MediaDecodeStreamState) -> Void)?
    var closes = 0
    var seeks: [Double] = []
    var outputs: [Result<MediaDecodeOutput?, MediaDecodeError>] = [.success(nil)]
    func read(completion: @escaping (Result<MediaDecodeOutput?, MediaDecodeError>) -> Void) { completion(outputs.removeFirst()) }
    func seek(to time: CMTime, completion: @escaping (Bool) -> Void) { seeks.append(time.seconds); completion(true) }
    func setStateHandler(_ handler: @escaping (MediaDecodeStreamState) -> Void) { self.handler = handler }
    func close() { closes += 1; handler?(.failed(.closed)) }
}

PREFETCH
READER

let queue = Queue()
let stream = MediaDecodeStream()
var opens = 0
var updates = 0
var reader: IsolatedChunkMediaDataReader?
func waiting(_ reader: IsolatedChunkMediaDataReader) -> Bool {
    if case .waitingForMoreData = reader.readSampleBuffer() { return true }
    return false
}
switch CommandLine.arguments[1] {
case "busy", "interrupted", "unavailable":
    let error: MediaDecodeError = CommandLine.arguments[1] == "busy" ? .busy : (CommandLine.arguments[1] == "interrupted" ? .interrupted : .unavailable)
    reader = IsolatedChunkMediaDataReader(queue: queue, isVideo: true, startAt: 2, updated: { updates += 1 }) { completion in
        opens += 1
        completion(opens == 1 ? .failure(error) : .success(stream))
    }
    precondition(reader!.isOpening && waiting(reader!), "Transient admission failed the fragment")
    precondition(updates == 0)
    queue.advance()
    precondition(opens == 2 && !reader!.isOpening)
    precondition(stream.seeks == [2])
    if case .endOfStream = reader!.readSampleBuffer() {} else { preconditionFailure("Recovered fragment did not complete") }
case "pressure":
    reader = IsolatedChunkMediaDataReader(queue: queue, isVideo: true, startAt: 0, updated: { updates += 1 }) { completion in
        opens += 1
        completion(opens <= 200 ? .failure(.busy) : .success(stream))
    }
    for _ in 0 ..< 200 { precondition(reader!.isOpening && waiting(reader!)); queue.advance() }
    precondition(opens == 201 && !reader!.isOpening)
case "cancel":
    reader = IsolatedChunkMediaDataReader(queue: queue, isVideo: true, startAt: 0, updated: {}) { completion in
        opens += 1; completion(.failure(.busy))
    }
    weak var weakReader = reader
    reader = nil
    precondition(weakReader == nil)
    queue.advance()
    precondition(opens == 1)
case "late":
    var pending: ((Result<IsolatedMediaReaderStream, MediaDecodeError>) -> Void)?
    reader = IsolatedChunkMediaDataReader(queue: queue, isVideo: true, startAt: 0, updated: {}) { pending = $0 }
    reader = nil
    pending?(.success(stream))
    precondition(stream.closes == 1)
case "poisoned", "rejected", "missing":
    let error: MediaDecodeError = CommandLine.arguments[1] == "poisoned" ? .poisoned : (CommandLine.arguments[1] == "missing" ? .missingTrack : .rejected)
    reader = IsolatedChunkMediaDataReader(queue: queue, isVideo: true, startAt: 0, updated: { updates += 1 }) { completion in
        opens += 1; completion(.failure(error))
    }
    precondition(!reader!.isOpening && updates == 1 && queue.timers.isEmpty && opens == 1)
    if error == .missingTrack {
        if case .endOfStream = reader!.readSampleBuffer() {} else { preconditionFailure("Missing track must end") }
    } else {
        if case .error = reader!.readSampleBuffer() {} else { preconditionFailure("Terminal payload was retried") }
    }
case "exhausted":
    reader = IsolatedChunkMediaDataReader(queue: queue, isVideo: true, startAt: 0, updated: { updates += 1 }) { completion in
        opens += 1; completion(.failure(.unavailable))
    }
    for _ in 0 ..< 10 { queue.advance() }
    precondition(opens == 4 && updates == 1 && !reader!.isOpening)
case "release":
    reader = IsolatedChunkMediaDataReader(queue: queue, isVideo: true, startAt: 0, updated: {}) { $0(.success(stream)) }
    precondition(stream.closes == 1, "Finished fragment retained the shared decoder reservation")
    precondition(reader!.videoRotationAngle == 1)
    if case .endOfStream = reader!.readSampleBuffer() {} else { preconditionFailure("Closing EOF changed the result") }
    reader = nil
    precondition(stream.closes == 1)
default: preconditionFailure("Unknown scenario")
}
