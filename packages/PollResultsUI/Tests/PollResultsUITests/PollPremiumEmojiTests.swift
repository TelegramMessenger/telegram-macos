import XCTest
import Foundation
import TelegramCore
import InputView
import LoomCore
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

    func testNonPremiumDropsPaidEmojiEntityWithoutLosingTextOrFormatting() {
        let original = input(file: file())
        let result = pollTextInputForSending(original, isPremium: false)
        XCTAssertTrue(customIds(result.messageTextEntities()).isEmpty)
        XCTAssertEqual(result.inputText, original.inputText)
        XCTAssertEqual(result.selectionRange, original.selectionRange)
        XCTAssertEqual(result.attributes, [.bold(3 ..< 9)])
        XCTAssertEqual(customIds(original.messageTextEntities()), [10])
    }

    func testNonPremiumKeepsKnownFreeCustomEmoji() {
        let original = input(file: file(premium: false))
        let result = pollTextInputForSending(original, isPremium: false)
        XCTAssertEqual(customIds(result.messageTextEntities()), [10])
        XCTAssertEqual(result.inputText, original.inputText)
        XCTAssertEqual(result.selectionRange, original.selectionRange)
        XCTAssertEqual(result.messageTextEntities(), original.messageTextEntities())
    }

    func testNonPremiumFlattensAnEmojiThatIsNotKnownToBeFree() {
        let files = [
            nil,
            file(11, premium: false),
            file(premium: false, custom: false),
            file(premium: false, namespace: Namespaces.Media.LocalFile),
        ]
        for file in files {
            let original = input(file: file)
            let result = pollTextInputForSending(original, isPremium: false)
            XCTAssertTrue(customIds(result.messageTextEntities()).isEmpty)
            XCTAssertEqual(result.inputText, original.inputText)
            XCTAssertEqual(result.attributes, [.bold(3 ..< 9)])
        }
    }

    func testPremiumInputRemainsUnchanged() {
        let files: [TelegramMediaFile?] = [file(), file(premium: false), nil]
        for file in files {
            let original = input(file: file)
            let result = pollTextInputForSending(original, isPremium: true)
            XCTAssertTrue(result === original)
            XCTAssertEqual(customIds(result.messageTextEntities()), [10])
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

    func testEveryPartOfAPollIsSanitizedForNonPremium() throws {
        let original = input(file: file())
        let prepared = state(original).forSending(isPremium: false)
        let poll = prepared.media(accountPeerId: accountPeerId)
        let solution = try XCTUnwrap(poll.results.solution)
        let description = prepared.descriptionState.textInputState()
        var parts = poll.options.map { ($0.text, $0.entities) }
        XCTAssertEqual(parts.count, 2)
        parts.append((poll.text, poll.textEntities))
        parts.append((solution.text, solution.entities))
        parts.append((description.inputText, description.messageTextEntities()))
        for (text, entities) in parts {
            XCTAssertEqual(text, original.inputText)
            XCTAssertEqual(entities, [MessageTextEntity(range: 3 ..< 9, type: .Bold)])
        }
        XCTAssertEqual(description.selectionRange, original.selectionRange)
        XCTAssertEqual(poll.options.map(\.addedBy), [accountPeerId, accountPeerId])
        XCTAssertEqual(poll.correctAnswers, [Data("0".utf8)])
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

    func testAddedOptionPayloadIsSanitizedForNonPremium() throws {
        let original = input(file: file())
        let option = try XCTUnwrap(state(original).addedOption(existingOptionCount: 4, accountPeerId: accountPeerId, timestamp: 100, isPremium: false))
        XCTAssertEqual(option.text, original.inputText)
        XCTAssertTrue(customIds(option.entities).isEmpty)
        XCTAssertEqual(option.opaqueIdentifier, Data("4".utf8))
        XCTAssertEqual(option.addedBy, accountPeerId)
        XCTAssertEqual(option.date, 100)
    }

    private func outgoingIds(_ draft: NewPollState, isPremium: Bool) throws -> [[Int64]] {
        let prepared = draft.forSending(isPremium: isPremium)
        let poll = prepared.media(accountPeerId: accountPeerId)
        let solution = try XCTUnwrap(poll.results.solution)
        let added = try XCTUnwrap(draft.addedOption(existingOptionCount: 2, accountPeerId: accountPeerId, timestamp: 100, isPremium: isPremium))
        let description = prepared.descriptionState.textInputState().messageTextEntities()
        return ([poll.textEntities, solution.entities, description, added.entities] + poll.options.map(\.entities)).map(customIds)
    }

    func testEveryOutgoingFieldKeepsOnlyTheEmojiThePersonMaySend() throws {
        let kept = Array(repeating: [Int64(10)], count: 6), dropped = Array(repeating: [Int64](), count: 6)
        XCTAssertEqual(try outgoingIds(state(input(file: file(premium: false))), isPremium: false), kept)
        XCTAssertEqual(try outgoingIds(state(input(file: nil)), isPremium: false), dropped)
        let draft = state(input(file: file()))
        XCTAssertEqual(draft.forSending(isPremium: true), draft)
        XCTAssertEqual(try outgoingIds(draft, isPremium: true), kept)
        XCTAssertEqual(try outgoingIds(draft.forSending(isPremium: true), isPremium: false), dropped)
        XCTAssertEqual(customIds(draft.textState.textInputState().messageTextEntities()), [10])
    }

    func testSanitizationPreservesOtherSettingsMediaAndDraft() {
        let media = file(20, premium: false, custom: false)
        var draft = state(input(file: file()))
        draft.descriptionMedia = .init(media: media)
        draft.solutionMedia = .init(media: media)
        let option = draft.options[0]
        draft.options[0] = NewPollOption(identifier: option.identifier, textState: option.textState, selected: option.selected, media: .init(media: media))
        let prepared = draft.forSending(isPremium: false)
        XCTAssertEqual(prepared.fields, draft.fields)
        XCTAssertEqual(prepared.options.map { $0.identifier }, draft.options.map { $0.identifier })
        XCTAssertEqual(prepared.options.map { $0.selected }, draft.options.map { $0.selected })
        XCTAssertEqual(prepared.options.map { $0.media }, draft.options.map { $0.media })
        XCTAssertEqual(prepared.descriptionMedia, draft.descriptionMedia)
        XCTAssertEqual(prepared.solutionMedia, draft.solutionMedia)
        let poll = prepared.media(accountPeerId: accountPeerId)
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

    func testEmptyAddedOptionStillCannotBeSubmitted() {
        let empty = state(ChatTextInputState(inputText: "   "))
        for isPremium in [false, true] {
            XCTAssertNil(empty.addedOption(existingOptionCount: 2, accountPeerId: accountPeerId, timestamp: 100, isPremium: isPremium))
        }
    }
}
