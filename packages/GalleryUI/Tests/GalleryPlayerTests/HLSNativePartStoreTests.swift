import Foundation
import HLSPlayback
import TelegramCore
import TelegramMedia
import XCTest
@testable import GalleryPlayer

final class HLSNativePartStoreTests: GalleryPlayerTestCase {
    private var outcomes: [HLSAppendOutcome] = []

    private func makeStore(_ data: Data? = GalleryPlayerTestCase.bytes) -> HLSNativePartStore {
        let video = file(480)
        if let data { store(video, data) }
        let reference = FileMediaReference.standalone(media: video)
        return HLSNativePartStore(engine: engine, files: [HLSNativeQualityFile(level: 0, file: reference, playlistFile: reference, size: 2100)], readTiming: probe.read)
    }

    private func make(_ index: Int, in store: HLSNativePartStore, level: Int = 0) {
        let start = Int64(100 + index * 1000)
        let request = HLSAppendRequest(key: key(index), initRange: 0 ..< 100, dataRange: start ..< start + 1000, nominalStart: Double(index) * 5, nominalEnd: Double(index + 1) * 5)
        store.makePart(level: level, request: request) { self.outcomes.append($0) }
    }

    private func key(_ index: Int) -> HLSSegmentKey { HLSSegmentKey(level: 0, index: index) }
    private func buffered(_ index: Int) -> HLSBufferedPart { HLSBufferedPart(key: key(index), start: Double(index) * 5, end: Double(index + 1) * 5) }
    private func isOnDisk(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    func testAPartHoldsTheInitAndItsSegment() {
        let store = makeStore()
        make(1, in: store)
        wait("the part is made") { !outcomes.isEmpty }
        XCTAssertEqual(outcomes, [.appended(start: 5, end: 10)])
        XCTAssertEqual(probe.parts, [Data(count: 100) + Data(repeating: 1, count: 1000)])
        let parts = store.parts(for: [buffered(1)])
        XCTAssertEqual(parts.map(\.content.file.path), probe.paths)
        XCTAssertEqual(parts.map(\.codecName), ["h264"])
        XCTAssertEqual(parts.map(\.content.ignoreAudioEditList), [true])
    }

    func testPartsAreOrderedAndLeaveTheDiskWithTheBuffer() {
        let store = makeStore()
        make(1, in: store)
        make(0, in: store)
        wait("both parts are made") { outcomes.count == 2 }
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
        wait("the part is made") { outcomes.count == 1 }
        make(0, in: store)
        wait("the part is made again") { outcomes.count == 2 }
        XCTAssertEqual(store.parts(for: [buffered(0)]).map(\.content.file.path), [probe.paths[1]])
        wait("the first part leaves the disk") { !isOnDisk(probe.paths[0]) }
        XCTAssertTrue(isOnDisk(probe.paths[1]))
    }

    func testUnknownLevelsAndMissingBytesFail() {
        let store = makeStore(nil)
        make(0, in: store, level: 1)
        make(0, in: store, level: -1)
        XCTAssertEqual(outcomes, [.failed, .failed])
        make(0, in: store)
        wait("the part fails") { outcomes.count == 3 }
        XCTAssertEqual(outcomes.last, .failed)
        XCTAssertEqual(probe.paths, [])
    }

    func testAPartWithoutTimesFailsAndLeavesTheDisk() {
        let store = makeStore(Data(repeating: 0xff, count: 2100))
        make(0, in: store)
        wait("the part fails") { !outcomes.isEmpty }
        XCTAssertEqual(outcomes, [.failed])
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
        XCTAssertEqual(outcomes, [])
        XCTAssertEqual(store.parts(for: [buffered(0)]).count, 0)
    }
}
