import Foundation
import ImageDecodeXPC
import MediaDecodeXPC
import PlatformServices
import TelegramCore
import XCTest
@testable import AIAssistantUI

final class AIAssistantAudioAttachmentTests: XCTestCase {
    func testAudioFileAttributeUsesIsolatedMetadataAndFallsBackWhenMissing() {
        let url = URL(fileURLWithPath: "/tmp/voice-note-draft.m4a")
        let tagged = MediaDecodeMetadata(duration: 12.6, audioDuration: 12.6, hasVideo: false, title: "Metadata Test", performer: "Test Artist")
        XCTAssertEqual(AIAssistantChatContents.audioFileAttribute(url: url, metadata: tagged), .Audio(isVoice: false, duration: 13, title: "Metadata Test", performer: "Test Artist", waveform: nil))
        let untitled = MediaDecodeMetadata(duration: 4.2, audioDuration: 4.2, hasVideo: false, title: nil, performer: "Solo Artist")
        XCTAssertEqual(AIAssistantChatContents.audioFileAttribute(url: url, metadata: untitled), .Audio(isVoice: false, duration: 4, title: "voice-note-draft", performer: "Solo Artist", waveform: nil))
        let blankTitle = MediaDecodeMetadata(duration: 5.0, audioDuration: 5.0, hasVideo: false, title: "", performer: "")
        XCTAssertEqual(AIAssistantChatContents.audioFileAttribute(url: url, metadata: blankTitle), .Audio(isVoice: false, duration: 5, title: "voice-note-draft", performer: nil, waveform: nil))
        XCTAssertEqual(AIAssistantChatContents.audioFileAttribute(url: url, metadata: nil), .Audio(isVoice: false, duration: 0, title: "voice-note-draft", performer: nil, waveform: nil))
        let invalid = MediaDecodeMetadata(duration: .nan, audioDuration: 0, hasVideo: false, title: nil, performer: nil)
        XCTAssertEqual(AIAssistantChatContents.audioFileAttribute(url: url, metadata: invalid), .Audio(isVoice: false, duration: 0, title: "voice-note-draft", performer: nil, waveform: nil))
    }

    func testAsyncAudioMetadataPropagatesThroughMediaDecodeClientWithoutBlockingImageQueue() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aiassistant-audio-\(UUID().uuidString).m4a")
        try Data([0x00, 0x01, 0x02, 0x03]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let values = ([8.6, 8.6, 0, 0, 0, 0, 0] as [Double]).map(MediaDecodeWire.word) + [0, 1]
        let service = HeadlessIsolatedHelpers.service(.mediaDecode) { request, _ in
            guard let kind = MediaDecodeCommand.Kind(request.operation), let command = MediaDecodeCommand(kind, request.payload) else { return .failure(.malformedInput) }
            switch command {
            case .warmUp: return .success(MediaDecodeReply(.done).data)
            case .metadata("m4a"): return .success(MediaDecodeReply(.facts, values: values, title: "Loaded Title", performer: "Loaded Artist").data)
            default: return .success(MediaDecodeReply(.rejected).data)
            }
        }
        let client = MediaDecodeClient { service }
        let requestStarted = expectation(description: "metadata request started")
        let imageQueueFree = expectation(description: "image decode queue unblocked while metadata pending")
        let done = expectation(description: "async metadata delivered")
        var pendingDeliver: (() -> Void)?
        var attribute: TelegramMediaFileAttribute?

        AIAssistantChatContents.loadAudioMetadata(
            for: [(1, url.path)],
            timeout: 5,
            isActive: { true },
            load: { path, reply in
                requestStarted.fulfill()
                pendingDeliver = { client.metadata(path: path, completion: reply) }
            },
            completion: { loaded in
                XCTAssertTrue(Thread.isMainThread)
                attribute = AIAssistantChatContents.audioFileAttribute(url: url, metadata: loaded[1])
                done.fulfill()
            }
        )
        wait(for: [requestStarted], timeout: 5)
        ImageDecodeClient.synchronousQueue.async {
            imageQueueFree.fulfill()
        }
        wait(for: [imageQueueFree], timeout: 2)
        pendingDeliver?()
        wait(for: [done], timeout: 5)
        XCTAssertEqual(attribute, .Audio(isVoice: false, duration: 9, title: "Loaded Title", performer: "Loaded Artist", waveform: nil))
    }

    func testAsyncAudioMetadataGrowsBusyBackoffAndResetsOnlyAfterNonBusy() {
        let firstMeta = MediaDecodeMetadata(duration: 3.4, audioDuration: 3.4, hasVideo: false, title: "First", performer: "Artist 1")
        let secondMeta = MediaDecodeMetadata(duration: 7.2, audioDuration: 7.2, hasVideo: false, title: "Second", performer: "Artist 2")
        let done = expectation(description: "busy backoff batch")
        var callsByPath: [String: Int] = [:]
        var delays: [TimeInterval] = []
        var loaded: [Int: MediaDecodeMetadata] = [:]

        AIAssistantChatContents.loadAudioMetadata(
            for: [(1, "/tmp/first.m4a"), (2, "/tmp/second.m4a")],
            timeout: 5,
            isActive: { true },
            load: { path, reply in
                let count = (callsByPath[path] ?? 0) + 1
                callsByPath[path] = count
                if path == "/tmp/first.m4a" {
                    reply(count <= 3 ? .failure(.busy) : .success(firstMeta))
                } else {
                    reply(count == 1 ? .failure(.busy) : .success(secondMeta))
                }
            },
            schedule: { delay, work in
                delays.append(delay)
                DispatchQueue.main.async(execute: work)
            },
            completion: { results in
                loaded = results
                done.fulfill()
            }
        )
        wait(for: [done], timeout: 5)
        XCTAssertEqual(callsByPath, ["/tmp/first.m4a": 4, "/tmp/second.m4a": 2])
        XCTAssertEqual(delays.count, 4)
        XCTAssertLessThan(delays[0], delays[1])
        XCTAssertLessThan(delays[1], delays[2])
        XCTAssertLessThan(delays[3], delays[2])
        XCTAssertEqual(loaded[1], firstMeta)
        XCTAssertEqual(loaded[2], secondMeta)
    }

    func testAsyncAudioMetadataStopsImmediatelyWhenDeliveryTokenBecomesInactive() {
        var activeDelay = true
        var delayCalls: [String] = []
        var delayCompleted = false
        let delayScheduled = expectation(description: "busy delay scheduled")
        let delaySettled = expectation(description: "cancelled delay settled")

        AIAssistantChatContents.loadAudioMetadata(
            for: [(1, "/tmp/a.m4a"), (2, "/tmp/b.m4a")],
            timeout: 5,
            isActive: { activeDelay },
            load: { path, reply in
                delayCalls.append(path)
                reply(.failure(.busy))
            },
            schedule: { _, work in
                delayScheduled.fulfill()
                activeDelay = false
                work()
                DispatchQueue.main.async { delaySettled.fulfill() }
            },
            completion: { _ in delayCompleted = true }
        )
        wait(for: [delayScheduled, delaySettled], timeout: 5)
        XCTAssertEqual(delayCalls, ["/tmp/a.m4a"])
        XCTAssertFalse(delayCompleted)

        var activeInFlight = true
        var inFlightCalls: [String] = []
        var inFlightCompleted = false
        let inFlightSettled = expectation(description: "cancelled in-flight settled")

        AIAssistantChatContents.loadAudioMetadata(
            for: [(1, "/tmp/c.m4a"), (2, "/tmp/d.m4a")],
            timeout: 5,
            isActive: { activeInFlight },
            load: { path, reply in
                inFlightCalls.append(path)
                activeInFlight = false
                reply(.success(MediaDecodeMetadata(duration: 2, title: "Ignored", performer: nil)))
                DispatchQueue.main.async { inFlightSettled.fulfill() }
            },
            completion: { _ in inFlightCompleted = true }
        )
        wait(for: [inFlightSettled], timeout: 5)
        XCTAssertEqual(inFlightCalls, ["/tmp/c.m4a"])
        XCTAssertFalse(inFlightCompleted)
    }

    func testAsyncAudioMetadataHandlesTerminalFailureAndTimeoutWithFallback() {
        let okMeta = MediaDecodeMetadata(duration: 6.1, audioDuration: 6.1, hasVideo: false, title: "Healthy", performer: "Band")
        let done = expectation(description: "failure and timeout batch")
        var callsByPath: [String: Int] = [:]
        var loaded: [Int: MediaDecodeMetadata] = [:]

        AIAssistantChatContents.loadAudioMetadata(
            for: [(1, "/tmp/rejected.m4a"), (2, "/tmp/busy-timeout.m4a"), (3, "/tmp/hung-timeout.m4a"), (4, "/tmp/ok.m4a")],
            timeout: 0.05,
            isActive: { true },
            load: { path, reply in
                callsByPath[path, default: 0] += 1
                switch path {
                case "/tmp/rejected.m4a": reply(.failure(.rejected))
                case "/tmp/busy-timeout.m4a": reply(.failure(.busy))
                case "/tmp/hung-timeout.m4a": break
                default: reply(.success(okMeta))
                }
            },
            completion: { results in
                loaded = results
                done.fulfill()
            }
        )
        wait(for: [done], timeout: 5)
        XCTAssertEqual(callsByPath["/tmp/rejected.m4a"], 1)
        XCTAssertGreaterThanOrEqual(callsByPath["/tmp/busy-timeout.m4a"] ?? 0, 1)
        XCTAssertEqual(callsByPath["/tmp/hung-timeout.m4a"], 1)
        XCTAssertEqual(callsByPath["/tmp/ok.m4a"], 1)
        XCTAssertEqual(
            AIAssistantChatContents.audioFileAttribute(url: URL(fileURLWithPath: "/tmp/rejected.m4a"), metadata: loaded[1]),
            .Audio(isVoice: false, duration: 0, title: "rejected", performer: nil, waveform: nil)
        )
        XCTAssertEqual(
            AIAssistantChatContents.audioFileAttribute(url: URL(fileURLWithPath: "/tmp/busy-timeout.m4a"), metadata: loaded[2]),
            .Audio(isVoice: false, duration: 0, title: "busy-timeout", performer: nil, waveform: nil)
        )
        XCTAssertEqual(
            AIAssistantChatContents.audioFileAttribute(url: URL(fileURLWithPath: "/tmp/hung-timeout.m4a"), metadata: loaded[3]),
            .Audio(isVoice: false, duration: 0, title: "hung-timeout", performer: nil, waveform: nil)
        )
        XCTAssertEqual(
            AIAssistantChatContents.audioFileAttribute(url: URL(fileURLWithPath: "/tmp/ok.m4a"), metadata: loaded[4]),
            .Audio(isVoice: false, duration: 6, title: "Healthy", performer: "Band", waveform: nil)
        )
    }
}
