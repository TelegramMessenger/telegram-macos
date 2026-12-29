import Foundation
import HLSPlayback
import TelegramCore
import XCTest
@testable import HLSStreaming

final class HLSNativePlaylistLoaderTests: MediaBoxTestCase {
    private var events: [String] = []

    private func quality(_ level: Int) -> HLSNativeQualityFile {
        let id = Int64(10 + level)
        return HLSNativeQualityFile(level: level, file: .standalone(media: makeTestFile(id: id, mimeType: "video/mp4", size: 3000)), playlistFile: .standalone(media: makeTestFile(id: id + 100, mimeType: "application/x-mpegurl", size: nil)), size: 3000)
    }

    private func playlist(_ id: Int64, segment: String = "2000@1000") -> Data {
        Data("#EXTM3U\n#EXT-X-TARGETDURATION:5\n#EXT-X-MAP:URI=\"mtproto:\(id)\",BYTERANGE=\"900@0\"\n#EXTINF:5\n#EXT-X-BYTERANGE:\(segment)\nmtproto:\(id)\n#EXT-X-ENDLIST\n".utf8)
    }

    private func start(_ files: [HLSNativeQualityFile], startLevel: Int = 0) -> HLSNativePlaylistLoader {
        let loader = HLSNativePlaylistLoader(engine: engine, userLocation: .other, files: files, startLevel: startLevel)
        loader.onPlaylist = { self.events.append("playlist \($0) \($1.segments.map(\.byteRange))") }
        loader.onPlaylistUnavailable = { self.events.append("unavailable \($0)") }
        loader.onPlaylistRejected = { self.events.append("rejected \($0)") }
        loader.start()
        return loader
    }

    private func store(_ file: HLSNativeQualityFile, _ data: Data) {
        engine.resources.storeResourceData(id: EngineMediaResource.Id(file.playlistFile.media.resource.id), data: data, synchronous: true)
    }

    func testAStoredPlaylistNeedsNoRequest() {
        store(quality(0), playlist(10))
        let loader = start([quality(0)])
        wait("the playlist arrives") { !events.isEmpty }
        settle()
        XCTAssertEqual(events, ["playlist 0 [Range(1000..<3000)]"])
        XCTAssertEqual(server.requests, [])
        loader.cancel()
    }

    func testAMissingPlaylistIsReportedOnceAndFetched() {
        let files = [quality(0), quality(1)]
        store(files[0], playlist(10))
        let loader = start(files, startLevel: 1)
        wait("the server is asked") { server.active == 1 }
        XCTAssertEqual(server.requests, [files[1].playlistFile.media.resource.id.stringRepresentation])
        server.send(playlist(11), end: true)
        wait("both playlists arrive") { events.count == 3 }
        settle()
        XCTAssertEqual(events.sorted(), ["playlist 0 [Range(1000..<3000)]", "playlist 1 [Range(1000..<3000)]", "unavailable 1"])
        XCTAssertLessThan(events.firstIndex(of: "unavailable 1")!, events.firstIndex(of: "playlist 1 [Range(1000..<3000)]")!)
        wait("the requests end") { server.active == 0 }
        loader.cancel()
    }

    func testPlaylistsThatDoNotFitTheirFileAreRejected() {
        for data in [playlist(11), playlist(10, segment: "2001@1000"), Data("<html>".utf8), Data([0xff, 0xfe])] {
            events = []
            store(quality(0), data)
            let loader = start([quality(0)])
            wait("the playlist is judged") { !events.isEmpty }
            XCTAssertEqual(events, ["rejected 0"])
            loader.cancel()
        }
    }

    func testACancelledLoaderDropsItsRequestAndStaysSilent() {
        let loader = start([quality(0)])
        wait("the server is asked") { server.active == 1 }
        loader.cancel()
        wait("the request is dropped") { server.active == 0 }
        store(quality(0), playlist(10))
        settle()
        XCTAssertEqual(events, ["unavailable 0"])
    }
}
