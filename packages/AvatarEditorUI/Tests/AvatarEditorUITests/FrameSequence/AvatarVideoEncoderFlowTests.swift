import Foundation
import PlatformServices
import XCTest
@testable import AvatarEditorUI

private final class EmptyPixels: PlatformImageStorage {
    func pixels() -> PlatformPixels? { nil }
}

private final class RecordingEncoder: PlatformVideoEncoder {
    let configuration: PlatformVideoEncoderConfiguration
    private let lock = NSLock()
    private var recordedTimes: [PlatformVideoTime] = []
    private var recordedEnd: PlatformVideoTime?
    private var cancels = 0
    private var finish: ((Bool) -> Void)?
    private let runs: Bool

    init(configuration: PlatformVideoEncoderConfiguration, runs: Bool) {
        self.configuration = configuration
        self.runs = runs
    }

    var times: [PlatformVideoTime] { lock.withLock { recordedTimes } }
    var end: PlatformVideoTime? { lock.withLock { recordedEnd } }
    var cancelCount: Int { lock.withLock { cancels } }

    func start(on queue: DispatchQueue, cancelled: @escaping () -> Bool, next: @escaping () -> PlatformVideoEncodingFrame, completed: @escaping (Bool) -> Void) {
        lock.withLock { finish = completed }
        guard runs else { return }
        queue.async { [self] in
            while !cancelled() {
                switch next() {
                case let .image(_, time):
                    lock.withLock { recordedTimes.append(time) }
                case let .finished(time):
                    lock.withLock { recordedEnd = time }
                    FileManager.default.createFile(atPath: configuration.output.path, contents: Data([1]))
                    completed(true)
                    return
                case .failed:
                    completed(false)
                    return
                }
            }
            completed(false)
        }
    }

    func finishLate(_ success: Bool) { lock.withLock { finish }?(success) }

    func cancel() { lock.withLock { cancels += 1 } }
}

final class AvatarVideoEncoderFlowTests: XCTestCase {
    private var previous: PlatformServicing?
    private var encoders: [RecordingEncoder] = []
    private let image = PlatformImage(width: 1, height: 1, storage: EmptyPixels())

    override func setUp() {
        previous = Platform.current
        encoders = []
    }

    override func tearDown() {
        if let previous { Platform.install(previous) }
        previous = nil
        for encoder in encoders { try? FileManager.default.removeItem(at: encoder.configuration.output) }
    }

    private func install(runs: Bool = true) {
        Platform.install(Platform.headless(videoEncoder: { [unowned self] configuration in
            let encoder = RecordingEncoder(configuration: configuration, runs: runs)
            encoders.append(encoder)
            return encoder
        }))
    }

    func testEncoderGetsTheAvatarSettingsForBothCodecs() throws {
        install()
        _ = try AvatarVideoExport(codec: "avc1")
        _ = try AvatarVideoExport(codec: "hvc1")
        XCTAssertEqual(encoders.map { $0.configuration.codec }, [.h264, .hevc])
        for encoder in encoders {
            XCTAssertEqual([encoder.configuration.width, encoder.configuration.height, encoder.configuration.bitRate, encoder.configuration.keyFrameInterval], [640, 640, 1_500_000, 3])
        }
    }

    func testFramesReachTheEncoderWithTheirTimesAndTheFileIsReported() throws {
        install()
        let export = try AvatarVideoExport(codec: "avc1")
        let encoder = try XCTUnwrap(encoders.first)
        var ticks: Int64 = 0
        let completed = expectation(description: "completed")
        var answers: [String?] = []
        export.start(queue: DispatchQueue(label: "avatar-flow-test"), isCancelled: { false }, next: { [image] in
            guard ticks < 3 else { return .finished(AvatarVideoTime(ticks: 3, timescale: 30)) }
            defer { ticks += 1 }
            return .frame(image, AvatarVideoTime(ticks: ticks, timescale: 30))
        }, completed: { path in
            answers.append(path)
            completed.fulfill()
        })
        wait(for: [completed], timeout: 5)
        XCTAssertEqual(answers.map { $0.map { URL(fileURLWithPath: $0) } }, [encoder.configuration.output])
        XCTAssertEqual(encoder.times.map { [$0.ticks, Int64($0.timescale)] }, [[0, 30], [1, 30], [2, 30]])
        XCTAssertEqual(encoder.end.map { [$0.ticks, Int64($0.timescale)] }, [3, 30])
        XCTAssertTrue(FileManager.default.fileExists(atPath: encoder.configuration.output.path))
    }

    func testFrameWithAnImpossibleTimeFailsTheRunAndLeavesNoFile() throws {
        install()
        let export = try AvatarVideoExport(codec: "avc1")
        let encoder = try XCTUnwrap(encoders.first)
        let completed = expectation(description: "completed")
        var answers: [String?] = []
        export.start(queue: DispatchQueue(label: "avatar-flow-test"), isCancelled: { false }, next: { [image] in
            .frame(image, AvatarVideoTime(ticks: -1, timescale: 30))
        }, completed: { path in
            answers.append(path)
            completed.fulfill()
        })
        wait(for: [completed], timeout: 5)
        XCTAssertEqual(answers.count, 1)
        XCTAssertNil(answers[0])
        XCTAssertFalse(FileManager.default.fileExists(atPath: encoder.configuration.output.path))
    }

    func testCancelStopsTheEncoderAndAnAnswerAfterwardsChangesNothing() throws {
        install(runs: false)
        let export = try AvatarVideoExport(codec: "avc1")
        let encoder = try XCTUnwrap(encoders.first)
        var answers: [String?] = []
        export.start(queue: DispatchQueue(label: "avatar-flow-test"), isCancelled: { false }, next: { .failed }, completed: { answers.append($0) })
        export.cancel()
        encoder.finishLate(true)
        XCTAssertEqual(answers.count, 1)
        XCTAssertNil(answers[0])
        XCTAssertEqual(encoder.cancelCount, 1)
    }
}
