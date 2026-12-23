import BoundedMemory
import Foundation
import IOSurface
import XCTest

final class BoundedMemoryTests: XCTestCase {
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
        XCTAssertEqual(word.value, 0)
        XCTAssertEqual(outer.value, 0)
    }

    func testSurfaceRangesAreChecked() throws {
        let target = try surface()
        let size = target.allocationSize
        let bytes = Data((0 ..< 16).map { UInt8($0) })
        XCTAssertTrue(SurfaceBytes.zero(target))
        for offset in [Int.min, -1, size + 1, Int.max] { XCTAssertFalse(SurfaceBytes.zero(target, offset: offset)) }
        for (offset, count) in [(-1, 1), (size, 1), (1, size), (0, -1)] { XCTAssertFalse(SurfaceBytes.zero(target, offset: offset, count: count)) }
        XCTAssertTrue(SurfaceBytes.zero(target, offset: size))
        XCTAssertTrue(SurfaceBytes.write(bytes, to: target, at: size - 16))
        XCTAssertFalse(SurfaceBytes.write(bytes, to: target, at: size - 15))
        XCTAssertFalse(SurfaceBytes.write(bytes, to: target, at: -1))
        XCTAssertFalse(SurfaceBytes.write(bytes, range: 8 ..< 17, to: target, at: 0))
        XCTAssertTrue(SurfaceBytes.write(Data(), to: target, at: size))
        XCTAssertTrue(SurfaceBytes.write(bytes[4 ..< 8], to: target, at: 0))
        XCTAssertEqual(SurfaceBytes.copy(target, offset: 0, count: 4), Data([4, 5, 6, 7]))
        XCTAssertEqual(SurfaceBytes.copy(target, offset: size - 16, count: 16), bytes)
        XCTAssertTrue(SurfaceBytes.zero(target, offset: size - 2))
        XCTAssertEqual(SurfaceBytes.copy(target, offset: size - 4, count: 4), Data([12, 13, 0, 0]))
        XCTAssertNil(SurfaceBytes.copy(target, offset: size - 15, count: 16))
        XCTAssertNil(SurfaceBytes.copy(target, offset: 0, count: -1))
        XCTAssertNil(SurfaceBytes.copy(target, offset: 0, count: Int.max))
        XCTAssertEqual(SurfaceBytes.copy(target, offset: size, count: 0), Data())
        XCTAssertNil(SurfaceBytes.copy(target, offset: size + 1, count: 0))
    }

    func testSurfaceRowsPadAndRejectShortSources() throws {
        let target = try surface()
        SurfaceBytes.zero(target)
        XCTAssertTrue(SurfaceBytes.write(Data(repeating: 0xFF, count: 64), to: target, at: 0))
        let source = Data([1, 2, 3, 9, 4, 5, 6, 9])
        XCTAssertTrue(SurfaceBytes.writeRows(source, from: 0, sourceRow: 4, rowBytes: 3, rows: 2, to: target, at: 0, targetRow: 5))
        XCTAssertEqual(SurfaceBytes.copy(target, offset: 0, count: 11), Data([1, 2, 3, 0, 0, 4, 5, 6, 0, 0, 0xFF]))
        XCTAssertFalse(SurfaceBytes.writeRows(source, from: 2, sourceRow: 4, rowBytes: 3, rows: 2, to: target, at: 0, targetRow: 5))
        XCTAssertFalse(SurfaceBytes.writeRows(source, from: 0, sourceRow: 4, rowBytes: 3, rows: 2, to: target, at: 0, targetRow: 2))
        XCTAssertFalse(SurfaceBytes.writeRows(source, from: 0, sourceRow: 2, rowBytes: 3, rows: 2, to: target, at: 0, targetRow: 5))
        XCTAssertFalse(SurfaceBytes.writeRows(source, from: 0, sourceRow: 4, rowBytes: 0, rows: 2, to: target, at: 0, targetRow: 5))
        XCTAssertFalse(SurfaceBytes.writeRows(source, from: 0, sourceRow: 4, rowBytes: 3, rows: 0, to: target, at: 0, targetRow: 5))
        XCTAssertFalse(SurfaceBytes.writeRows(source, from: 0, sourceRow: 4, rowBytes: 3, rows: 2, to: target, at: target.allocationSize - 9, targetRow: 5))
        XCTAssertFalse(SurfaceBytes.writeRows(source, from: 0, sourceRow: 4, rowBytes: 3, rows: Int.max, to: target, at: 0, targetRow: Int.max))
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

    func testSurfaceContextsAreBoundedByTheAllocation() throws {
        let target = try surface(rowBytes: 16, height: 4)
        let space = CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        XCTAssertNil(SurfaceBytes.context(target, width: 4, height: target.allocationSize / 16 + 1, bytesPerRow: 16, space: space, bitmapInfo: info))
        XCTAssertNil(SurfaceBytes.context(target, offset: 1, width: 4, height: target.allocationSize / 16, bytesPerRow: 16, space: space, bitmapInfo: info))
        XCTAssertNil(SurfaceBytes.context(target, width: 0, height: 1, bytesPerRow: 16, space: space, bitmapInfo: info))
        XCTAssertNil(SurfaceBytes.context(target, width: 4, height: 1, bytesPerRow: 15, space: space, bitmapInfo: info))
        let context = try XCTUnwrap(SurfaceBytes.context(target, width: 4, height: 4, bytesPerRow: 16, space: space, bitmapInfo: info))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        let pixel = try XCTUnwrap(SurfaceBytes.copy(target, offset: 0, count: 4))
        XCTAssertGreaterThan(pixel[2], 200)
        XCTAssertEqual(pixel[3], 255)
        XCTAssertNotNil(SurfaceBytes.pixelBuffer(target))
    }

    func testHeapRenderAllocatesExactlyAndRejectsInvalidSizes() throws {
        let space = CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let prefix = Data([1, 2, 3])
        for (width, height, row, limit) in [(0, 1, 4, 64), (1, 0, 4, 64), (1, 1, 0, 64), (1, 1, 3, 64), (2, 2, 8, 18), (Int.max, 2, Int.max, Int.max), (1, 1, 4, 0)] {
            XCTAssertNil(HeapBytes.render(prefix: prefix, width: width, height: height, bytesPerRow: row, space: space, bitmapInfo: info, limit: limit) { _ in true }, "\(width) \(height) \(row) \(limit)")
        }
        XCTAssertNil(HeapBytes.render(prefix: prefix, width: 1, height: 1, bytesPerRow: 4, space: space, bitmapInfo: info, limit: 64) { _ in false })
        let small = try XCTUnwrap(HeapBytes.render(prefix: prefix, width: 1, height: 1, bytesPerRow: 4, space: space, bitmapInfo: info, limit: 7) { context in
            context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        })
        XCTAssertEqual(small.count, 7)
        XCTAssertEqual(small.prefix(3), prefix)
        XCTAssertEqual(small.last, 255)
        XCTAssertGreaterThan(small[5], 200)
        let large = try XCTUnwrap(HeapBytes.render(width: 64, height: 64, bytesPerRow: 256, space: space, bitmapInfo: info, limit: 1 << 20) { _ in true })
        XCTAssertEqual(large.count, 256 * 64)
        XCTAssertTrue(large.allSatisfy { $0 == 0 })
        var escaped: CGContext?
        let kept = HeapBytes.render(width: 2, height: 2, bytesPerRow: 8, space: space, bitmapInfo: info, limit: 64) { context in
            escaped = context
            return true
        }
        XCTAssertEqual(kept?.count, 16)
        escaped?.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        escaped = nil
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

    func testDigestsMatchKnownValuesAndCheckRanges() {
        let abc = Data("abc".utf8)
        XCTAssertEqual(HeapBytes.sha256(abc)?.map { String(format: "%02x", $0) }.joined(), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(HeapBytes.sha256(Data())?.count, 32)
        XCTAssertEqual(HeapBytes.sha256(Data("xabcx".utf8) as CFData, range: 1 ..< 4), HeapBytes.sha256(abc))
        XCTAssertNil(HeapBytes.sha256(abc as CFData, range: 1 ..< 4))
        XCTAssertNil(HeapBytes.sha256(abc as CFData, range: -1 ..< 2))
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
}
