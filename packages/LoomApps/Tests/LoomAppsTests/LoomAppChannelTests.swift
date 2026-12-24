import Foundation
#if os(Windows)
import WinSDK
#endif
@testable import LoomAppsCore
import XCTest

final class LoomAppChannelTests: XCTestCase {
    private let queue = DispatchQueue(label: "loomapps.channel.tests")

    private func channel(read: Pipe, write: Pipe) throws -> LoomAppChannel {
        try XCTUnwrap(LoomAppChannel(duplicatingRead: read.fileHandleForReading,
                                     write: write.fileHandleForWriting, deliveryQueue: queue))
    }

    func testFramesArriveInOrderAndWhole() throws {
        let forward = Pipe(), back = Pipe()
        let sender = try channel(read: back, write: forward), receiver = try channel(read: forward, write: back)
        let blob = Data((0 ..< LoomAppWire.maximumBlobBytes).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let frames = [LoomAppFrame(.hello, ["version": .int(1)]), LoomAppFrame(.document, ["id": .string("a")], blob: blob), LoomAppFrame(.quit)]
        let arrived = expectation(description: "frames")
        var received: [LoomAppFrame] = []
        receiver.onFrame = {
            received.append($0)
            if received.count == frames.count { arrived.fulfill() }
        }
        receiver.start()
        for frame in frames { XCTAssertTrue(sender.send(frame)) }
        wait(for: [arrived], timeout: 10)
        XCTAssertTrue(queue.sync { received } == frames)
        sender.close()
        receiver.close()
    }

    func testSendingToAClosedPeerEndsTheChannel() throws {
        let forward = Pipe(), back = Pipe()
        let sender = try channel(read: back, write: forward)
        let ended = expectation(description: "end")
        sender.onEnd = {
            XCTAssertEqual($0, .closed)
            ended.fulfill()
        }
        sender.start()
        forward.fileHandleForReading.closeFile()
        XCTAssertTrue(sender.send(LoomAppFrame(.hello)))
        wait(for: [ended], timeout: 10)
        XCTAssertFalse(sender.isOpen)
        XCTAssertFalse(sender.send(LoomAppFrame(.hello)))
    }

    func testMalformedInputEndsTheChannel() throws {
        let input = Pipe(), output = Pipe()
        let receiver = try channel(read: input, write: output)
        let ended = expectation(description: "end")
        receiver.onFrame = { _ in XCTFail("unexpected frame") }
        receiver.onEnd = {
            XCTAssertEqual($0, .malformed)
            ended.fulfill()
        }
        receiver.start()
        input.fileHandleForWriting.write(Data(repeating: 0xff, count: 8))
        wait(for: [ended], timeout: 10)
    }

    func testQueueLimitEndsTheChannel() throws {
        let forward = Pipe(), back = Pipe()
        let sender = try channel(read: back, write: forward)
        let ended = expectation(description: "end")
        sender.onEnd = {
            XCTAssertEqual($0, .overloaded)
            ended.fulfill()
        }
        let frame = LoomAppFrame(.document, blob: Data(count: LoomAppWire.maximumBlobBytes))
        let sent = (0 ..< 10).prefix { _ in sender.send(frame) }.count
        XCTAssertEqual(sent, LoomAppChannel.maximumQueuedBytes / LoomAppWire.maximumBlobBytes - 1)
        wait(for: [ended], timeout: 10)
        forward.fileHandleForReading.closeFile()
    }

    func testStartAfterCloseLeavesReusedDescriptorsOpen() throws {
        let input = Pipe(), output = Pipe()
        let channel = try channel(read: input, write: output)
        channel.close()
        queue.sync {}
        #if os(Windows)
        let process = GetCurrentProcess()
        let reused = (0 ..< 16).compactMap { _ -> HANDLE? in
            var copy: HANDLE?
            return DuplicateHandle(process, input.fileHandleForReading._handle, process, &copy, 0, false, DWORD(DUPLICATE_SAME_ACCESS)) ? copy : nil
        }
        XCTAssertEqual(reused.count, 16)
        channel.start()
        for handle in reused {
            var flags: DWORD = 0
            XCTAssertTrue(GetHandleInformation(handle, &flags), "handle \(handle) was closed")
        }
        for handle in reused { CloseHandle(handle) }
        #else
        let reused = (0 ..< 16).map { _ in dup(input.fileHandleForReading.fileDescriptor) }
        channel.start()
        for descriptor in reused { XCTAssertEqual(fcntl(descriptor, F_GETFD), 0, "descriptor \(descriptor) was closed") }
        for descriptor in reused { close(descriptor) }
        #endif
    }
}
