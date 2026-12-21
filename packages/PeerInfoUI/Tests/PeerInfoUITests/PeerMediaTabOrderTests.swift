import TelegramCore
import TelegramLinks
import XCTest
@testable import PeerInfoUI

final class PeerMediaTabOrderTests: XCTestCase {
    func testPreferredTabMovesFirstAndHistoryMaskPreservesLoading() {
        let result = rows(primary: .posts, hideHistory: true, photoExists: true)
        XCTAssertEqual(result.map(\.tag), [.stories, .savedMessages, .gifts, .archiveStories, .members, .file, .saved,
                                           .photoOrVideo, .polls, .commonGroups, .similarChannels, .similarBots])
        XCTAssertEqual(result.filter(\.exists).map(\.tag), [.stories, .gifts, .archiveStories, .members, .similarChannels, .similarBots])
        XCTAssertEqual(result.filter { !$0.hasLoaded }.map(\.tag), [.savedMessages, .saved, .commonGroups])
    }

    func testSavedTabPlacementDependsOnPhotoAvailability() {
        let result = rows(primary: nil, hideHistory: false, photoExists: false)
        XCTAssertEqual(result.map(\.tag), [.savedMessages, .stories, .gifts, .archiveStories, .members, .saved, .file,
                                           .photoOrVideo, .polls, .commonGroups, .similarChannels, .similarBots])
        XCTAssertFalse(result[7].exists)
        XCTAssertFalse(result[5].hasLoaded)
        XCTAssertEqual(rows(primary: nil, hideHistory: false, photoExists: false, channel: true).filter(\.exists).map(\.tag).prefix(7),
                       [.savedMessages, .stories, .archiveStories, .members, .saved, .file, .gifts])
    }

    private func rows(primary: TelegramProfileTab?, hideHistory: Bool, photoExists: Bool, channel: Bool = false) -> [PeerMediaTabAvailability] {
        orderPeerMediaTabs(general: [(.file, true, true), (.photoOrVideo, photoExists, true)], saved: (.saved, true, false),
            first: [(.savedMessages, true, false), (.stories, true, true), (.gifts, true, true), (.archiveStories, true, true), (.members, true, true)],
            last: [(.polls, true, true), (.commonGroups, true, false), (.similarChannels, true, true), (.similarBots, true, true)],
            mainTab: primary, opensWithoutHistory: hideHistory, channel: channel)
    }
}
