import TelegramCore
import XCTest
@testable import FeatureScreensUI

func folder(_ id: Int32, _ title: String = "", shared: Bool = false, links: Bool = false, include: [EnginePeer.Id] = [], exclude: [EnginePeer.Id] = [], muted: Bool = false) -> ChatListFilter {
    var peers = ChatListFilterIncludePeers()
    peers.setPeers(include)
    return .filter(id: id, title: ChatFolderTitle(text: title, entities: [], enableAnimations: true), emoticon: nil, data: ChatListFilterData(isShared: shared, hasSharedLinks: links, categories: .groups,
        excludeMuted: muted, excludeRead: false, excludeArchived: false, includePeers: peers, excludePeers: exclude, color: nil))
}

final class FolderEditorSaveTests: XCTestCase {
    func testDoneKeepsWhatHappenedToTheFolderMeanwhile() {
        let chats = (1 ... 5).map { EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value($0)) }, (a, b, c, d, e) = (chats[0], chats[1], chats[2], chats[3], chats[4])
        let opened = folder(2, "Work", include: [a, b], exclude: [c]), meanwhile = folder(2, "Work", include: [e, a, b])
        for (edited, known, now, expected) in [
            (folder(2, "Office", include: [d, a], exclude: [c]), opened, [meanwhile], [folder(2, "Office", include: [d, e, a])]), (folder(2, "Office"), opened, [], []),
            (folder(2, "Work", include: [a, b], exclude: [c, e]), opened, [meanwhile], [folder(2, "Work", include: [a, b], exclude: [e])]), (folder(2, "Work", include: [a, b]), meanwhile, [meanwhile], [folder(2, "Work", include: [a, b])]),
            (folder(2, "Work", include: [a, b], exclude: [c], muted: true), opened, [meanwhile], [folder(2, "Work", include: [e, a, b], muted: true)]),
        ] { XCTAssertEqual(FolderEditor.storing(edited, replacing: known, in: now), expected) }
    }

    func testUnchangedFolderKeepsTheStoredFolders() {
        let opened = folder(2, "Work"), changedElsewhere = folder(2, "Team"), other = folder(3, "News")
        XCTAssertEqual(FolderEditor.storing(opened, replacing: opened, in: [changedElsewhere, other]), [changedElsewhere, other])
        XCTAssertEqual(FolderEditor.storing(opened, replacing: opened, in: [other]), [other])
    }

    func testEditedAndNewFoldersAreStored() {
        let opened = folder(2, "Work"), edited = folder(2, "Office"), other = folder(3, "News")
        XCTAssertEqual(FolderEditor.storing(edited, replacing: opened, in: [opened, other]), [edited, other])
        XCTAssertEqual(FolderEditor.storing(opened, replacing: nil, in: [other]), [other, opened])
    }

    func testFoldersAndLinksStopAtTheLimitOfTheAccount() {
        for (name, current, premium, folderLimit, linkLimit, folders, links) in [
            ("both full, free", folder(1), false, 1, 0, true, true), ("both full, Premium", folder(1), true, 1, 0, true, false), ("an own shared folder takes no new place", folder(1, shared: true, links: true), true, 1, 0, false, true),
            ("a joined folder takes one", folder(1, shared: true), false, 1, 0, true, true), ("room for both", folder(1), false, 2, 1, false, false),
        ] {
            let limits = folderSharingLimits([folder(9, shared: true)], current: current, links: nil, isPremium: premium, folderLimit: folderLimit, linkLimit: linkLimit)
            XCTAssertEqual(limits.limitFilters, folders, name)
            XCTAssertEqual(limits.limitInvites, links, name)
        }
    }
}
