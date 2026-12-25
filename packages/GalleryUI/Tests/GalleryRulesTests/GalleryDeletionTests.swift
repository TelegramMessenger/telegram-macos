import XCTest
@testable import GalleryRules

final class GalleryDeletionTests: XCTestCase {
    private typealias Message = GalleryDeletion.Message

    private let removable = Message(canDelete: true, canDeleteForEveryone: true, mustDeleteForEveryone: false, isProtectedIncoming: false)
    private let onlyMine = Message(canDelete: true, canDeleteForEveryone: false, mustDeleteForEveryone: false, isProtectedIncoming: false)
    private let post = Message(canDelete: true, canDeleteForEveryone: false, mustDeleteForEveryone: true, isProtectedIncoming: false)
    private let protected = Message(canDelete: true, canDeleteForEveryone: false, mustDeleteForEveryone: false, isProtectedIncoming: true)
    private let imported = Message(canDelete: true, canDeleteForEveryone: true, mustDeleteForEveryone: false, isProtectedIncoming: true)

    private func check(_ messages: [Message], isSavedMessages: Bool = false, offers: Bool, must: Bool = false,
                       file: StaticString = #filePath, line: UInt = #line) {
        guard let deletion = GalleryDeletion(messages, isSavedMessages: isSavedMessages) else { return XCTFail("The messages can be deleted", file: file, line: line) }
        XCTAssertEqual(deletion.offersEveryone, offers, "offers", file: file, line: line)
        XCTAssertEqual(deletion.mustDeleteForEveryone, must, "must", file: file, line: line)
    }

    func testSavedMessagesDoNotOfferDeletingForYourself() {
        check([removable], isSavedMessages: true, offers: false)
        check([removable, removable], isSavedMessages: true, offers: false)
        check([onlyMine], isSavedMessages: true, offers: false)
    }

    func testPrivateChatsAndGroupsOfferDeletingForEveryone() {
        check([removable], offers: true)
        check([removable, removable], offers: true)
    }

    func testChannelsSupergroupsAndSecretChatsAlwaysDeleteForEveryone() {
        check([post], offers: false, must: true)
        check([post, post], offers: false, must: true)
    }

    func testAMixedAlbumOffersNothingItCannotDoForEveryPhoto() {
        check([onlyMine], offers: false)
        check([removable, onlyMine], offers: false)
        check([post, onlyMine], offers: false)
    }

    func testIncomingMessagesTheServerProtectsAreNotOffered() {
        check([protected], offers: false)
        check([removable, protected], offers: false)
        check([imported], offers: false)
        check([removable, imported], offers: true)
    }

    func testAMessageThatCannotBeDeletedAsksNothing() {
        let locked = Message(canDelete: false, canDeleteForEveryone: true, mustDeleteForEveryone: false, isProtectedIncoming: false)
        XCTAssertNil(GalleryDeletion([locked], isSavedMessages: false))
        XCTAssertNil(GalleryDeletion([removable, locked], isSavedMessages: false))
    }
}
