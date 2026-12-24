import BoundedMemory
import Foundation
#if BOUNDED_MEMORY_NATIVE
import IOSurface
#endif
import XCTest

final class BoundedMemoryTests: XCTestCase {
    private func checkRanges<S: ByteStorage>(_ storage: S.Type, _ target: S.Buffer, size: Int) {
        let bytes = Data((0 ..< 16).map { UInt8($0) })
        XCTAssertTrue(storage.zero(target))
        XCTAssertTrue(storage.contains(target, offset: size, count: 0))
        XCTAssertFalse(storage.contains(target, offset: Int.max, count: Int.max))
        XCTAssertFalse(storage.write(bytes, range: Int.min ..< Int.max, to: target, at: 0))
        XCTAssertFalse(storage.write(bytes, range: Int.max ..< Int.max, to: target, at: 0))
        XCTAssertTrue(storage.write(bytes, range: 16 ..< 16, to: target, at: size))
        XCTAssertFalse(storage.write(bytes, range: 0 ..< 0, to: target, at: size + 1))
        for offset in [Int.min, -1, size + 1, Int.max] { XCTAssertFalse(storage.zero(target, offset: offset)) }
        for (offset, count) in [(-1, 1), (size, 1), (1, size), (0, -1)] { XCTAssertFalse(storage.zero(target, offset: offset, count: count)) }
        XCTAssertTrue(storage.zero(target, offset: size))
        XCTAssertTrue(storage.write(bytes, to: target, at: size - 16))
        XCTAssertFalse(storage.write(bytes, to: target, at: size - 15))
        XCTAssertFalse(storage.write(bytes, to: target, at: -1))
        XCTAssertFalse(storage.write(bytes, range: 8 ..< 17, to: target, at: 0))
        XCTAssertTrue(storage.write(Data(), to: target, at: size))
        XCTAssertTrue(storage.write(bytes[2...], range: 2 ..< 6, to: target, at: 0))
        XCTAssertEqual(storage.copy(target, offset: 0, count: 4), Data([4, 5, 6, 7]))
        XCTAssertTrue(storage.write(bytes[4 ..< 8], to: target, at: 0))
        XCTAssertEqual(storage.copy(target, offset: 0, count: 4), Data([4, 5, 6, 7]))
        XCTAssertEqual(storage.copy(target, offset: size - 16, count: 16), bytes)
        XCTAssertTrue(storage.zero(target, offset: size - 2))
        XCTAssertEqual(storage.copy(target, offset: size - 4, count: 4), Data([12, 13, 0, 0]))
        XCTAssertNil(storage.copy(target, offset: size - 15, count: 16))
        XCTAssertNil(storage.copy(target, offset: 0, count: -1))
        XCTAssertNil(storage.copy(target, offset: 0, count: Int.max))
        XCTAssertEqual(storage.copy(target, offset: size, count: 0), Data())
        XCTAssertNil(storage.copy(target, offset: size + 1, count: 0))
    }

    private func checkRows<S: ByteStorage>(_ storage: S.Type, _ target: S.Buffer, size: Int) {
        XCTAssertTrue(storage.zero(target))
        XCTAssertTrue(storage.write(Data(repeating: 0xFF, count: 64), to: target, at: 0))
        let source = Data([1, 2, 3, 9, 4, 5, 6, 9])
        XCTAssertTrue(storage.writeRows(source, from: 0, sourceRow: 4, rowBytes: 3, rows: 2, to: target, at: 0, targetRow: 5))
        XCTAssertEqual(storage.copy(target, offset: 0, count: 11), Data([1, 2, 3, 0, 0, 4, 5, 6, 0, 0, 0xFF]))
        XCTAssertTrue(storage.writeRows(source.dropFirst(), from: 1, sourceRow: 3, rowBytes: 3, rows: 2, to: target, at: size - 8, targetRow: 4))
        XCTAssertEqual(storage.copy(target, offset: size - 8, count: 8), Data([3, 9, 4, 0, 5, 6, 9, 0]))
        XCTAssertTrue(storage.writeRows(source, from: 7, sourceRow: Int.max, rowBytes: 1, rows: 1, to: target, at: size - 1, targetRow: 1))
        XCTAssertTrue(storage.writeRows(source, from: 0, sourceRow: 4, rowBytes: 4, rows: 2, to: target, at: 16, targetRow: 4))
        XCTAssertEqual(storage.copy(target, offset: 16, count: 8), source)
        let before = storage.copy(target, offset: 0, count: size)
        XCTAssertFalse(storage.writeRows(source, from: 2, sourceRow: 4, rowBytes: 3, rows: 2, to: target, at: 0, targetRow: 5))
        XCTAssertFalse(storage.writeRows(source, from: 0, sourceRow: 4, rowBytes: 3, rows: 2, to: target, at: 0, targetRow: 2))
        XCTAssertFalse(storage.writeRows(source, from: 0, sourceRow: 2, rowBytes: 3, rows: 2, to: target, at: 0, targetRow: 5))
        XCTAssertFalse(storage.writeRows(source, from: 0, sourceRow: 4, rowBytes: 0, rows: 2, to: target, at: 0, targetRow: 5))
        XCTAssertFalse(storage.writeRows(source, from: 0, sourceRow: 4, rowBytes: 3, rows: 0, to: target, at: 0, targetRow: 5))
        XCTAssertFalse(storage.writeRows(source, from: 0, sourceRow: 4, rowBytes: 3, rows: 2, to: target, at: size - 9, targetRow: 5))
        for value in [Int.min, -1, Int.max] {
            XCTAssertFalse(storage.writeRows(source, from: value, sourceRow: 4, rowBytes: 3, rows: 2, to: target, at: 0, targetRow: 4))
            XCTAssertFalse(storage.writeRows(source, from: 0, sourceRow: value, rowBytes: 3, rows: 2, to: target, at: 0, targetRow: 4))
            XCTAssertFalse(storage.writeRows(source, from: 0, sourceRow: 4, rowBytes: value, rows: 2, to: target, at: 0, targetRow: 4))
            XCTAssertFalse(storage.writeRows(source, from: 0, sourceRow: 4, rowBytes: 3, rows: value, to: target, at: 0, targetRow: 4))
            XCTAssertFalse(storage.writeRows(source, from: 0, sourceRow: 4, rowBytes: 3, rows: 2, to: target, at: value, targetRow: 4))
            XCTAssertFalse(storage.writeRows(source, from: 0, sourceRow: 4, rowBytes: 3, rows: 2, to: target, at: 0, targetRow: value))
        }
        XCTAssertFalse(storage.writeRows(source, from: 0, sourceRow: 4, rowBytes: 3, rows: Int.max, to: target, at: 0, targetRow: Int.max))
        XCTAssertEqual(storage.copy(target, offset: 0, count: size), before)
    }

    func testDataRangesAndRows() {
        for size in [64, 65, 4097] {
            let buffer = DataBytes(Data(count: size + 3).dropFirst(3))
            checkRanges(DataBytes.self, buffer, size: size)
            checkRows(DataBytes.self, buffer, size: size)
            XCTAssertEqual(buffer.data.count, size)
        }
    }

    func testDataSlicesAndEmptyRanges() {
        for size in [0, 1, 13, 14, 15, 16, 255] {
            let data = Data(repeating: 7, count: size + 1).dropFirst()
            let buffer = DataBytes(data)
            XCTAssertTrue(DataBytes.write(data, to: buffer, at: 0))
            XCTAssertTrue(DataBytes.write(Data(), to: buffer, at: size))
            XCTAssertFalse(DataBytes.write(data, to: buffer, at: 1))
            XCTAssertFalse(DataBytes.zero(buffer, offset: 1, count: Int.max))
            XCTAssertEqual(DataBytes.copy(buffer, offset: size, count: 0), Data())
            XCTAssertEqual(buffer.data, data)
            XCTAssertTrue(DataBytes.zero(buffer))
            XCTAssertEqual(buffer.data, Data(count: size))
        }
    }

    func testOverlappingDataWritesUseTheOriginalBytes() {
        let buffer = DataBytes(Data(0 ..< 64).dropFirst(3))
        XCTAssertTrue(DataBytes.write(buffer.data, range: 0 ..< 32, to: buffer, at: 1))
        XCTAssertEqual(buffer.data.dropFirst().prefix(32), Data(3 ..< 35))
        XCTAssertTrue(DataBytes.writeRows(buffer.data, from: 1, sourceRow: 4, rowBytes: 3, rows: 3, to: buffer, at: 5, targetRow: 5))
        XCTAssertEqual(DataBytes.copy(buffer, offset: 5, count: 15), Data([3, 4, 5, 0, 0, 7, 8, 9, 0, 0, 11, 12, 13, 0, 0]))
    }

    #if BOUNDED_MEMORY_NATIVE
    private func surface(rowBytes: Int = 64, height: Int = 1) throws -> IOSurface {
        try XCTUnwrap(IOSurface(properties: [.width: rowBytes / 4, .height: height, .bytesPerElement: 4, .bytesPerRow: rowBytes, .pixelFormat: kCVPixelFormatType_32BGRA]))
    }

    func testBoardWordsRejectOffsetsOutsideTheSurface() throws {
        let board = try surface()
        let size = board.allocationSize
        for offset in [-4, -1, 1, 2, 3, size - 3, size - 2, size - 1, size, size + 4, Int.max - 3, Int.max] {
            XCTAssertNil(BoardWord(board, offset: offset), "\(offset)")
        }
        let first = try XCTUnwrap(BoardWord(board, offset: 0))
        let last = try XCTUnwrap(BoardWord(board, offset: size - 4))
        first.value = 0xDEADBEEF
        last.value = 7
        XCTAssertEqual(first.value, 0xDEADBEEF)
        XCTAssertEqual(last.value, 7)
        XCTAssertEqual(SurfaceBytes.copy(board, offset: 0, count: 4), Data([0xEF, 0xBE, 0xAD, 0xDE]))
        XCTAssertEqual(SurfaceBytes.copy(board, offset: size - 4, count: 4), Data([7, 0, 0, 0]))
    }

    func testAWorkerThreadCarriesTheMarkerOfItsRequest() throws {
        let surface = try XCTUnwrap(IOSurface(properties: [.width: 16, .height: 1, .bytesPerElement: 4]))
        let word = try XCTUnwrap(BoardWord(surface, offset: 8)), queue = DispatchQueue(label: "worker")
        XCTAssertEqual(BMCrashCurrent(), 0)
        word.withCrashMarker {
            let current = BMCrashCurrent()
            XCTAssertNotEqual(current, 0)
            queue.async(execute: BoardCrashMarker.carrying { XCTAssertEqual(BMCrashCurrent(), current) })
            queue.sync {}
            BoardWord.withoutCrashMarker { XCTAssertEqual(BMCrashCurrent(), 0) }
        }
        let idle = expectation(description: "worker keeps no marker")
        queue.async { XCTAssertEqual(BMCrashCurrent(), 0); idle.fulfill() }
        wait(for: [idle], timeout: 1)
        XCTAssertEqual(BMCrashCurrent(), 0)
    }

    func testCrashMarkerRestoresThePreviousMarker() throws {
        let board = try surface()
        let word = try XCTUnwrap(BoardWord(board, offset: 8))
        let outer = try XCTUnwrap(BoardWord(board, offset: 12))
        let result: Int = outer.withCrashMarker {
            word.withCrashMarker {
                BoardWord.withoutCrashMarker { 3 }
            } + 1
        }
        XCTAssertEqual(result, 4)
        enum Failure: Error { case expected }
        outer.withCrashMarker {
            let previous = BMCrashCurrent()
            do {
                try word.withCrashMarker { throw Failure.expected }
            } catch {
                XCTAssertEqual(BMCrashCurrent(), previous)
            }
        }
        XCTAssertEqual(BMCrashCurrent(), 0)
        XCTAssertEqual(word.value, 0)
        XCTAssertEqual(outer.value, 0)
    }

    func testSurfaceRangesAreChecked() throws {
        let target = try surface()
        checkRanges(SurfaceBytes.self, target, size: target.allocationSize)
    }

    func testSurfaceRowsPadAndRejectShortSources() throws {
        let target = try surface()
        checkRows(SurfaceBytes.self, target, size: target.allocationSize)
    }

    func testOverlappingNativeWritesKeepTheSourceAlive() throws {
        let target = try surface()
        XCTAssertTrue(SurfaceBytes.write(Data(0 ..< 64), to: target, at: 0))
        try autoreleasepool {
            let source = try XCTUnwrap(BMSurfaceCreateBytesNoCopy(target, 3, 61, true))
            XCTAssertTrue(target.isInUse)
            XCTAssertTrue(BMSurfaceWrite(target, 4, source, 0, 32))
            XCTAssertEqual(SurfaceBytes.copy(target, offset: 4, count: 32), Data(3 ..< 35))
            XCTAssertTrue(BMSurfaceWriteRows(target, 8, 5, source, 1, 4, 3, 3))
            XCTAssertEqual(SurfaceBytes.copy(target, offset: 8, count: 15), Data([3, 4, 5, 0, 0, 7, 8, 9, 0, 0, 11, 12, 13, 0, 0]))
        }
        XCTAssertFalse(target.isInUse)
    }

    func testBoardWordRetainsOnlyItsOwnSurface() throws {
        weak var retained: IOSurface?
        var word: BoardWord?
        try autoreleasepool {
            let board = try surface()
            retained = board
            word = try XCTUnwrap(BoardWord(board, offset: 4))
            XCTAssertEqual(word, BoardWord(board, offset: 4))
            XCTAssertNotEqual(word, BoardWord(board, offset: 8))
            XCTAssertNotEqual(word, BoardWord(try surface(), offset: 4))
            XCTAssertEqual(word?.surface.allocationSize, board.allocationSize)
        }
        XCTAssertNotNil(retained)
        word?.withCrashMarker { XCTAssertNotEqual(BMCrashCurrent(), 0) }
        XCTAssertEqual(BMCrashCurrent(), 0)
        word = nil
        XCTAssertNil(retained)
    }

    func testSurfaceViewsKeepTheSurfaceAlive() throws {
        var provider: CGDataProvider?
        weak var weakSurface: IOSurface?
        try autoreleasepool {
            let target = try surface()
            weakSurface = target
            XCTAssertTrue(SurfaceBytes.write(Data([9, 8, 7, 6]), to: target, at: 4))
            XCTAssertNil(SurfaceBytes.dataProvider(target, offset: target.allocationSize, count: 1))
            provider = SurfaceBytes.dataProvider(target, offset: 4, count: 4, useCount: true)
            XCTAssertTrue(target.isInUse)
        }
        XCTAssertNotNil(weakSurface)
        XCTAssertEqual(provider?.data as Data?, Data([9, 8, 7, 6]))
        provider = nil
        XCTAssertNil(weakSurface)
    }

    func testHeapRowsCompactAndRejectShortSources() throws {
        let source = Data([1, 2, 9, 3, 4, 9]) as CFData
        XCTAssertEqual(HeapBytes.rows(of: source, sourceRow: 3, rowBytes: 2, rows: 2, prefix: Data([7])), Data([7, 1, 2, 3, 4]))
        XCTAssertEqual(HeapBytes.rows(of: source, sourceRow: 3, rowBytes: 2, rows: 2, targetRow: 4), Data([1, 2, 0, 0, 3, 4, 0, 0]))
        XCTAssertEqual(HeapBytes.rows(of: source, sourceRow: 6, rowBytes: 6, rows: 1), Data([1, 2, 9, 3, 4, 9]))
        XCTAssertNil(HeapBytes.rows(of: source, from: 1, sourceRow: 3, rowBytes: 3, rows: 2))
        XCTAssertNil(HeapBytes.rows(of: source, sourceRow: 3, rowBytes: 2, rows: 3))
        XCTAssertNil(HeapBytes.rows(of: source, sourceRow: 1, rowBytes: 2, rows: 2))
        XCTAssertNil(HeapBytes.rows(of: source, sourceRow: 3, rowBytes: 2, rows: 2, targetRow: 1))
        XCTAssertNil(HeapBytes.rows(of: source, sourceRow: 3, rowBytes: 0, rows: 2))
        XCTAssertNil(HeapBytes.rows(of: source, sourceRow: 3, rowBytes: 2, rows: 0))
        XCTAssertNil(HeapBytes.rows(of: source, from: -1, sourceRow: 3, rowBytes: 2, rows: 1))
        XCTAssertNil(HeapBytes.rows(of: source, sourceRow: Int.max, rowBytes: 2, rows: 2))
    }

    func testFileReadsRequireTheWholeLength() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        for count in [1, 13, 14, 15, 4097] {
            let bytes = Data((0 ..< count).map { UInt8(truncatingIfNeeded: $0 &* 31) })
            try bytes.write(to: url)
            let descriptor = open(url.path, O_RDONLY)
            XCTAssertGreaterThanOrEqual(descriptor, 0)
            defer { close(descriptor) }
            XCTAssertEqual(HeapBytes.read(descriptor: descriptor, count: count, positional: true), bytes)
            XCTAssertNil(HeapBytes.read(descriptor: descriptor, count: count + 1, positional: true))
            XCTAssertEqual(HeapBytes.read(descriptor: descriptor, count: count, positional: false), bytes)
            XCTAssertNil(HeapBytes.read(descriptor: descriptor, count: 1, positional: false))
        }
        XCTAssertNil(HeapBytes.read(descriptor: -1, count: 1, positional: true))
        XCTAssertNil(HeapBytes.read(descriptor: 0, count: 0, positional: true))
        XCTAssertNil(HeapBytes.read(descriptor: 0, count: -1, positional: true))
    }

    func testDataProvidersAreBoundedAndKeepTheirBytes() throws {
        var bytes = Data((0 ..< 32).map { UInt8($0) })
        let slice = bytes[8 ..< 24]
        for (offset, count) in [(-1, 1), (0, 0), (0, 17), (16, 1), (17, 0), (Int.max, 1), (1, Int.max)] {
            XCTAssertNil(HeapBytes.dataProvider(slice, offset: offset, count: count), "\(offset) \(count)")
            XCTAssertNil(HeapBytes.dataProvider(slice as NSData, offset: offset, count: count), "\(offset) \(count)")
        }
        let provider = try XCTUnwrap(HeapBytes.dataProvider(slice, offset: 4, count: 12))
        let reference = try XCTUnwrap(HeapBytes.dataProvider(NSData(data: slice), offset: 0, count: 16))
        bytes[12] = 0xFF
        bytes = Data()
        XCTAssertEqual(provider.data as Data?, Data((12 ..< 24).map { UInt8($0) }))
        XCTAssertEqual(reference.data as Data?, Data((8 ..< 24).map { UInt8($0) }))
    }

    func testCallbackContextsResolveOnlyLiveTokens() {
        final class Box {
            let value: Int
            init(_ value: Int) { self.value = value }
        }
        let contexts = CallbackContexts<Box>()
        let first = contexts.register(Box(1))
        let second = contexts.register(Box(2))
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(contexts.value(BMContextToken(BMContextFromToken(first)))?.value, 1)
        XCTAssertEqual(contexts.remove(first)?.value, 1)
        XCTAssertNil(contexts.value(first))
        XCTAssertNil(contexts.value(0))
        XCTAssertNil(contexts.value(UInt.max))
        XCTAssertEqual(contexts.with(Box(3)) { contexts.value($0)?.value }, 3)
        XCTAssertEqual(contexts.remove(second)?.value, 2)
        XCTAssertEqual(BMContextToken(nil), 0)
    }
    #endif
}
