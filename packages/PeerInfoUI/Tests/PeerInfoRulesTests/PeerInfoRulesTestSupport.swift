import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest
@testable import PeerInfoRules

enum Tab: Int32, PeerMediaTab {
    case stories = -6, gifts, savedMessages, members, archiveStories, photoOrVideo, saved, file, webpage, music, voice, gifs, commonGroups, similarChannels, similarBots, polls
}

enum ProfileDocument {
    private static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/PeerInfoUI/Loom")

    private static func source(_ name: String) throws -> String {
        try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8).replacingOccurrences(of: "\r\n", with: "\n")
    }

    static func runtime(_ name: String, state: [String: Value] = [:]) throws -> LoomRustSession {
        let libraries = LoomTelegramLibraries.registry()
        let document = try LoomCompiler.compile(source(name), prelude: LoomPrelude.telegram, libraries: libraries, modules: { path, _ in
            LoomModuleSource(id: path, text: try source(String(path.dropFirst(2))))
        })
        return LoomRustSession(document: document, initialState: state, libraries: libraries, trust: .app)
    }

    static func navigation() throws -> PeerMediaNavigation<Tab> {
        let runtime = try runtime("peer.info.media-navigation.loom")
        return PeerMediaNavigation { event, facts in
            XCTAssertTrue(runtime.handle(event, [facts]), event)
            return runtime.value(of: "result") ?? .null
        }
    }
}
