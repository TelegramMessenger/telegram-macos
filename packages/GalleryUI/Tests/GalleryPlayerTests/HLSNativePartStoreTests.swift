import Foundation
import LottiePlayer
import TelegramCore
import TelegramMedia
import XCTest
@testable import GalleryPlayer

final class HLSNativePartStoreTests: GalleryPlayerTestCase {
    private var timings: [IsolatedMediaTiming?] = []

    private func makeStore(_ data: Data? = GalleryPlayerTestCase.bytes) -> HLSNativePartStore {
        let video = file(480)
        if let data { store(video, data) }
        return HLSNativePartStore(engine: engine, files: [480: .standalone(media: video)], readTiming: probe.read)
    }

    private func make(_ index: Int, in store: HLSNativePartStore, quality: Int = 480) {
        let start = Int64(100 + index * 1000)
        store.make(HLSPartKey(quality: quality, index: index), header: 0 ..< 100, segment: start ..< start + 1000) { self.timings.append($0) }
    }

    private func key(_ index: Int) -> HLSPartKey { HLSPartKey(quality: 480, index: index) }
    private func buffered(_ index: Int) -> (key: HLSPartKey, start: Double, end: Double) { (key(index), Double(index) * 5, Double(index + 1) * 5) }
    private func isOnDisk(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    func testAPartHoldsTheInitAndItsSegment() {
        let store = makeStore()
        make(1, in: store)
        wait("the part is made") { !timings.isEmpty }
        XCTAssertEqual(timings.map { $0?.video?.start }, [5])
        XCTAssertEqual(timings.map { $0?.video?.duration }, [5])
        XCTAssertEqual(probe.parts, [Data(count: 100) + Data(repeating: 1, count: 1000)])
        let parts = store.parts(for: [buffered(1)])
        XCTAssertEqual(parts.map(\.content.file.path), probe.paths)
        XCTAssertEqual(parts.map(\.codecName), ["h264"])
        XCTAssertEqual(parts.map { [$0.startTime, $0.endTime] }, [[5, 10]])
        XCTAssertEqual(parts.map(\.content.ignoreAudioEditList), [true])
    }

    func testPartsAreOrderedAndLeaveTheDiskWithTheBuffer() {
        let store = makeStore()
        make(1, in: store)
        make(0, in: store)
        wait("both parts are made") { timings.count == 2 }
        XCTAssertEqual(store.parts(for: [buffered(1), buffered(0)]).map(\.startTime), [0, 5])
        let dropped = store.parts(for: [buffered(0), buffered(1)])[0].content.file.path
        let kept = store.parts(for: [buffered(1)]).map(\.content.file.path)
        wait("the dropped part leaves the disk") { !isOnDisk(dropped) }
        XCTAssertEqual(kept.map(isOnDisk), [true])
        store.removeAll()
        wait("the other part leaves the disk") { !isOnDisk(kept[0]) }
        XCTAssertEqual(store.parts(for: [buffered(1)]).count, 0)
    }

    func testAPartMadeAgainReplacesTheFirst() {
        let store = makeStore()
        make(0, in: store)
        wait("the part is made") { timings.count == 1 }
        make(0, in: store)
        wait("the part is made again") { timings.count == 2 }
        XCTAssertEqual(store.parts(for: [buffered(0)]).map(\.content.file.path), [probe.paths[1]])
        wait("the first part leaves the disk") { !isOnDisk(probe.paths[0]) }
        XCTAssertTrue(isOnDisk(probe.paths[1]))
    }

    func testARemovedPartLeavesTheDiskAtOnce() {
        let store = makeStore()
        make(0, in: store)
        wait("the part is made") { timings.count == 1 }
        XCTAssertTrue(isOnDisk(probe.paths[0]))
        store.remove(keys: [key(0)])
        wait("the part leaves the disk") { !isOnDisk(probe.paths[0]) }
    }

    func testUnknownQualitiesAndMissingBytesFail() {
        let store = makeStore(nil)
        make(0, in: store, quality: 720)
        make(0, in: store, quality: -1)
        XCTAssertEqual(timings.map { $0 == nil }, [true, true])
        make(0, in: store)
        wait("the part fails") { timings.count == 3 }
        XCTAssertTrue(timings[2] == nil)
        XCTAssertEqual(probe.paths, [])
    }

    func testAPartWithoutTimesFailsAndLeavesTheDisk() {
        let store = makeStore(Data(repeating: 0xff, count: 2100))
        make(0, in: store)
        wait("the part fails") { !timings.isEmpty }
        XCTAssertEqual(timings.map { $0 == nil }, [true])
        wait("the file leaves the disk") { !isOnDisk(probe.paths[0]) }
        XCTAssertEqual(store.parts(for: [buffered(0)]).count, 0)
    }

    func testAPartRemovedWhileItIsMadeStaysSilentAndLeavesTheDisk() {
        let store = makeStore()
        probe.isPaused = true
        make(0, in: store)
        wait("the times are read") { !probe.paths.isEmpty }
        store.remove(keys: [key(0)])
        probe.resume()
        wait("the file leaves the disk") { !isOnDisk(probe.paths[0]) }
        settle()
        XCTAssertTrue(timings.isEmpty)
        XCTAssertEqual(store.parts(for: [buffered(0)]).count, 0)
    }
}
