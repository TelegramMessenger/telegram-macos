import XCTest
import Foundation
import TelegramCore
import InputView
import LoomCore
import InputDataUI
@testable import PollResultsUI

final class PollPremiumEmojiTests: XCTestCase {
    private let accountPeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))

    private func file(_ id: Int64 = 10, premium: Bool = true, custom: Bool = true, namespace: Int32 = Namespaces.Media.CloudFile) -> TelegramMediaFile {
        return TelegramMediaFile(
            fileId: EngineMedia.Id(namespace: namespace, id: id),
            partialReference: nil,
            resource: LocalFileMediaResource(fileId: id),
            previewRepresentations: [],
            videoThumbnails: [],
            immediateThumbnailData: nil,
            mimeType: "application/x-tgsticker",
            size: nil,
            attributes: custom ? [.CustomEmoji(isPremium: premium, isSingleColor: false, alt: "😀", packReference: nil)] : [],
            alternativeRepresentations: []
        )
    }

    private func input(file: TelegramMediaFile?, fileId: Int64 = 10) -> ChatTextInputState {
        return ChatTextInputState(inputText: "😀 answer", selectionRange: 2 ..< 2, attributes: [.animated(0 ..< 2, "fixture", fileId, file, nil), .bold(3 ..< 9)])
    }

    private func customIds(_ entities: [MessageTextEntity]) -> [Int64] {
        return entities.compactMap { entity in
            if case let .CustomEmoji(_, fileId) = entity.type {
                return fileId
            }
            return nil
        }
    }

    private func state(_ input: ChatTextInputState) -> NewPollState {
        let text = input.textInputState()
        return NewPollState(
            fields: [
                "mode": "quiz", "isAnonymous": false, "allowAddingOptions": true, "allowRevoting": true, "shuffleOptions": true,
                "limitDuration": true, "deadlineTimeout": 3600, "hideResults": true, "restrictToSubscribers": true,
            ],
            options: [
                NewPollOption(identifier: "first", textState: text, selected: true),
                NewPollOption(identifier: "second", textState: text, selected: false),
            ],
            quizExplanation: text,
            textState: text,
            descriptionState: text
        )
    }

    func testOnlyPremiumKeepsMoreThanKnownFreeEmojiWithTheTextAndFormattingOfBoth() {
        let files = [
            (file(premium: false), true),
            (file(), false),
            (nil, false),
            (file(11, premium: false), false),
            (file(premium: false, custom: false), false),
            (file(premium: false, namespace: Namespaces.Media.LocalFile), false),
        ]
        for (file, isKept) in files {
            let original = input(file: file)
            let result = pollTextInputForSending(original, isPremium: false)
            XCTAssertEqual(customIds(result.messageTextEntities()), isKept ? [10] : [])
            XCTAssertEqual(result.inputText, original.inputText)
            XCTAssertEqual(result.selectionRange, original.selectionRange)
            XCTAssertEqual(result.messageTextEntities(), isKept ? original.messageTextEntities() : [MessageTextEntity(range: 3 ..< 9, type: .Bold)])
            XCTAssertEqual(customIds(original.messageTextEntities()), [10])
            XCTAssertTrue(pollTextInputForSending(original, isPremium: true) === original)
        }
    }

    func testPlainUnicodeEmojiAndOtherFormattingAreUnchanged() {
        let original = ChatTextInputState(inputText: "😀 answer", selectionRange: 0 ..< 9, attributes: [.bold(3 ..< 9), .italic(0 ..< 2)])
        for isPremium in [false, true] {
            XCTAssertEqual(pollTextInputForSending(original, isPremium: isPremium), original)
        }
    }

    func testMixedPaidFreeAndUnknownEmojiPreserveOnlyKnownFreeEntities() {
        let original = ChatTextInputState(inputText: "😀😀😀", selectionRange: 6 ..< 6, attributes: [
            .animated(0 ..< 2, "paid", 10, file(), nil),
            .animated(2 ..< 4, "free", 11, file(11, premium: false), nil),
            .animated(4 ..< 6, "unknown", 12, nil, nil),
            .spoiler(0 ..< 6)
        ])
        let result = pollTextInputForSending(original, isPremium: false)
        XCTAssertEqual(customIds(result.messageTextEntities()), [11])
        XCTAssertEqual(result.inputText, original.inputText)
        XCTAssertEqual(result.selectionRange, original.selectionRange)
        XCTAssertTrue(result.messageTextEntities().contains(MessageTextEntity(range: 2 ..< 4, type: .CustomEmoji(stickerPack: nil, fileId: 11))))
        XCTAssertTrue(result.attributes.contains(.spoiler(0 ..< 6)))
    }

    func testQuizSendsAttachmentOnlyExplanation() throws {
        let media = file(20, premium: false, custom: false)
        var draft = state(input(file: nil))
        draft.quizExplanation = ChatTextInputState(inputText: "").textInputState()
        draft.solutionMedia = .init(media: media)
        let solution = try XCTUnwrap(draft.media(accountPeerId: accountPeerId).results.solution)
        XCTAssertEqual(solution.text, "")
        XCTAssertTrue(solution.media?.isEqual(to: media) == true)
        draft.fields = ["isAnonymous": false]
        XCTAssertNil(draft.media(accountPeerId: accountPeerId).results.solution)
    }

    private func assertOutgoingEmoji(_ expected: [Int64], draft: NewPollState, prepared: NewPollState, isPremium: Bool) throws {
        let poll = prepared.media(accountPeerId: accountPeerId)
        let solution = try XCTUnwrap(poll.results.solution)
        let added = try XCTUnwrap(draft.addedOption(existingOptionCount: 4, accountPeerId: accountPeerId, timestamp: 100, isPremium: isPremium))
        let description = prepared.descriptionState.textInputState()
        let texts = [(poll.text, poll.textEntities), (solution.text, solution.entities), (description.inputText, description.messageTextEntities())]
        let options = poll.options + [added]
        XCTAssertEqual(options.map(\.addedBy), [accountPeerId, accountPeerId, accountPeerId])
        for (text, entities) in texts + options.map({ ($0.text, $0.entities) }) {
            XCTAssertEqual(text, "😀 answer")
            XCTAssertEqual(customIds(entities), expected)
            XCTAssertTrue(entities.contains(MessageTextEntity(range: 3 ..< 9, type: .Bold)))
        }
        XCTAssertEqual(description.selectionRange, draft.descriptionState.textInputState().selectionRange)
        XCTAssertEqual(poll.correctAnswers, [Data("0".utf8)])
        XCTAssertEqual(added.opaqueIdentifier, Data("4".utf8))
        XCTAssertEqual(added.date, 100)
    }

    func testEveryOutgoingFieldKeepsOnlyTheEmojiThePersonMaySend() throws {
        let cases: [(TelegramMediaFile?, Bool, [Int64])] = [(file(premium: false), false, [10]), (file(), true, [10]), (file(), false, []), (nil, false, [])]
        for (file, isPremium, expected) in cases {
            let draft = state(input(file: file))
            let authored = draft.forSending(isPremium: true)
            XCTAssertEqual(authored, draft)
            try assertOutgoingEmoji(expected, draft: draft, prepared: authored.forSending(isPremium: isPremium), isPremium: isPremium)
            XCTAssertEqual(customIds(draft.textState.textInputState().messageTextEntities()), [10])
        }
    }

    func testSanitizationPreservesOtherSettingsMediaAndDraft() {
        let media = file(20, premium: false, custom: false)
        var draft = state(input(file: file()))
        draft.descriptionMedia = .init(media: media)
        draft.solutionMedia = .init(media: media)
        let option = draft.options[0]
        draft.options[0] = NewPollOption(identifier: option.identifier, textState: option.textState, selected: option.selected, media: .init(media: media))
        var prepared = draft.forSending(isPremium: false)
        let poll = prepared.media(accountPeerId: accountPeerId)
        (prepared.textState, prepared.descriptionState, prepared.quizExplanation) = (draft.textState, draft.descriptionState, draft.quizExplanation)
        for index in draft.options.indices {
            prepared.options[index].textState = draft.options[index].textState
        }
        XCTAssertEqual(prepared, draft)
        XCTAssertTrue(poll.openAnswers)
        XCTAssertFalse(poll.revotingDisabled)
        XCTAssertTrue(poll.shuffleAnswers)
        XCTAssertTrue(poll.hideResultsUntilClose)
        XCTAssertTrue(poll.restrictToSubscribers)
        XCTAssertEqual(poll.deadlineTimeout, 3600)
        XCTAssertTrue(poll.attachedMedia?.isEqual(to: media) == true)
        XCTAssertTrue(poll.options[0].media?.isEqual(to: media) == true)
        XCTAssertTrue(poll.results.solution?.media?.isEqual(to: media) == true)
        XCTAssertEqual(customIds(draft.textState.textInputState().messageTextEntities()), [10])
    }

    func testTrimmedSpacesKeepEntitiesOnTheirText() throws {
        let padded = ChatTextInputState(inputText: "  😀 answer ", selectionRange: 0 ..< 0, attributes: [.animated(2 ..< 4, "fixture", 10, file(), nil), .bold(5 ..< 12)])
        let expected = [
            MessageTextEntity(range: 3 ..< 9, type: .Bold),
            MessageTextEntity(range: 0 ..< 2, type: .CustomEmoji(stickerPack: nil, fileId: 10))
        ]
        let poll = state(padded).media(accountPeerId: accountPeerId)
        XCTAssertEqual(poll.text, "😀 answer")
        XCTAssertEqual(poll.textEntities, expected)
        XCTAssertEqual(poll.options.map(\.text), ["😀 answer", "😀 answer"])
        XCTAssertEqual(poll.options.map(\.entities), [expected, expected])
        let added = try XCTUnwrap(state(padded).addedOption(existingOptionCount: 2, accountPeerId: accountPeerId, timestamp: 100, isPremium: true))
        XCTAssertEqual(added.text, "😀 answer")
        XCTAssertEqual(added.entities, expected)
    }
}
