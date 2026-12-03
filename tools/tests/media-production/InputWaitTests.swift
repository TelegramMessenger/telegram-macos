final class InputWaitTests: XCTestCase {
    func testNetworkInterruptionLongerThanSevenSecondsDoesNotReturnIOError() {
        let input = Input()
        input.handler = { _, _, reply in
            DispatchQueue.global().asyncAfter(deadline: .now() + 7.2) { reply(Data([1, 2, 3, 4])) }
        }
        let marker = UnsafeMutableRawPointer.allocate(byteCount: 4, alignment: 4)
        defer { marker.deallocate() }
        let reader = MediaDecodeInputReader(input: input, marker: marker)
        var bytes = [UInt8](repeating: 0, count: 4)
        let count = bytes.withUnsafeMutableBufferPointer { reader.read(offset: 0, destination: $0.baseAddress!, count: 4) }
        XCTAssertEqual(count, 4)
        XCTAssertEqual(bytes, [1, 2, 3, 4])
    }
}

extension InputWaitTests {
    func testCancellationUnblocksPendingReadAndRejectsFurtherReads() {
        let input = Input()
        let entered = expectation(description: "range requested")
        let response = NSLock()
        var delayed: ((Data?) -> Void)?
        input.handler = { _, _, reply in
            response.lock(); delayed = reply; response.unlock()
            entered.fulfill()
        }
        let marker = UnsafeMutableRawPointer.allocate(byteCount: 4, alignment: 4)
        defer { marker.deallocate() }
        let reader = MediaDecodeInputReader(input: input, marker: marker)
        let finished = expectation(description: "cancelled worker")
        DispatchQueue.global().async {
            var bytes = [UInt8](repeating: 0, count: 4)
            XCTAssertEqual(bytes.withUnsafeMutableBufferPointer { reader.read(offset: 0, destination: $0.baseAddress!, count: 4) }, -1)
            XCTAssertEqual(bytes, [0, 0, 0, 0])
            finished.fulfill()
        }
        wait(for: [entered], timeout: 1)
        reader.cancel()
        wait(for: [finished], timeout: 1)
        response.lock(); let late = delayed; response.unlock()
        late?(Data([1, 2, 3, 4]))
        reader.cancel()
        var bytes = [UInt8](repeating: 0, count: 4)
        XCTAssertEqual(bytes.withUnsafeMutableBufferPointer { reader.read(offset: 0, destination: $0.baseAddress!, count: 4) }, -1)
    }

    func testBoundedAndDuplicateRepliesDoNotOverwriteTheRead() {
        let input = Input()
        input.handler = { _, _, reply in
            reply(Data([1, 2, 3, 4]))
            reply(Data([5, 6, 7, 8]))
        }
        let marker = UnsafeMutableRawPointer.allocate(byteCount: 4, alignment: 4)
        defer { marker.deallocate() }
        let reader = MediaDecodeInputReader(input: input, marker: marker)
        var bytes = [UInt8](repeating: 0, count: 4)
        XCTAssertEqual(bytes.withUnsafeMutableBufferPointer { reader.read(offset: 0, destination: $0.baseAddress!, count: 4) }, 4)
        XCTAssertEqual(bytes, [1, 2, 3, 4])
        input.handler = { _, _, reply in reply(Data(repeating: 1, count: 5)) }
        XCTAssertEqual(bytes.withUnsafeMutableBufferPointer { reader.read(offset: 0, destination: $0.baseAddress!, count: 4) }, -1)
        input.handler = { _, _, reply in reply(Data()) }
        XCTAssertEqual(bytes.withUnsafeMutableBufferPointer { reader.read(offset: 4, destination: $0.baseAddress!, count: 4) }, 0)
    }
}
