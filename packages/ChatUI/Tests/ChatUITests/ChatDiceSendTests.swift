import ChatHistoryModel
import ChatInputText
import TelegramCore
import XCTest

extension ChatHistoryMediaModeTests {
    func testAnEmojiOfTheDiceListIsSentAsDice() throws {
        let shared = try sharedCardAccount(), contents = AssistantContents(.welcomeMessages)
        let context = MediaModeTestContext(account: shared.account, accountManager: shared.accountManager)
        context.appConfiguration.data = .dictionary(["emojies_send_dice": .array([.string("🎲"), .string("❤\u{fe0f}")])])
        func sent(_ text: String, to namespace: EnginePeer.Id.Namespace = Namespaces.Peer.CloudUser, in context: MediaModeTestContext) -> String? {
            let peerId = EnginePeer.Id(namespace: namespace, id: ._internalFromInt64Value(2))
            _ = Sender.enqueue(input: ChatTextInputState(inputText: text), context: context, peerId: peerId, replyId: nil, threadId: nil, customChatContents: contents)
            guard contents.enqueued.count == 1, case let .message(text, _, _, media, _, _, _, _, _, _) = contents.enqueued[0] else { return nil }
            return (media?.media as? TelegramMediaDice).map { "dice \($0.emoji)\(text)" } ?? text
        }
        XCTAssertEqual(sent("🎲", in: context), "dice 🎲")
        XCTAssertEqual(sent("❤", in: context), "dice ❤")
        XCTAssertEqual(sent("🎲 1", in: context), "🎲 1")
        XCTAssertEqual(sent("🎲", to: Namespaces.Peer.SecretChat, in: context), "🎲")
        XCTAssertEqual(sent("🎲", in: shared), "🎲")
    }

    func testOnlyThePartWithTheLinkShowsItsPreview() throws {
        let shared = try sharedCardAccount(), contents = AssistantContents(.welcomeMessages), words = String(repeating: "word ", count: 900)
        let page = TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: Namespaces.Media.LocalWebpage, id: 1), content: .Pending(0, "https://example.org"))
        for (text, shown) in [("example.org " + words + words, [true, false, false]), (words + "example.org", [false, true]), ("example.org", [true])] {
            _ = Sender.enqueue(input: ChatTextInputState(inputText: text), context: shared, peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), replyId: nil, threadId: nil, mediaPreview: page, customChatContents: contents)
            XCTAssertEqual(contents.enqueued.map { if case let .message(_, _, _, media, _, _, _, _, _, _) = $0 { media != nil } else { false } }, shown)
        }
    }

    func testAnAlbumEndsWhereAFileBegins() throws {
        let shared = try sharedCardAccount(), contents = AssistantContents(.welcomeMessages)
        let photo = TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: 2), partialReference: nil, resource: LocalFileMediaResource(fileId: 2), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/png", size: 1, attributes: [], alternativeRepresentations: [])
        func sent(_ kinds: String, hidden: Set<Int> = [], silent: Bool = false, at date: Date? = nil) -> [EnqueueMessage] {
            _ = Sender.enqueue(media: kinds.map { $0 == "p" ? photo as EngineRawMedia : file }, caption: ChatTextInputState(inputText: "all"), context: shared, peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), replyId: nil, threadId: nil, isCollage: true, silent: silent, atDate: date, customChatContents: contents, spoilerIndices: hidden)
            return contents.enqueued
        }
        for (kinds, groups, caption) in [("fppff", [1, 2, 2], 1), ("pppppppppp", [10], 0), ("ppppppppppp", [10, 1], 0), ("pppppppppfppppppppppp", [9, 1, 10, 1], 0), ("ppppppppppfp", [10, 1, 1], 0), ("fffffffffff", [10, 1], 10)] {
            let messages = sent(kinds), keys = messages.map(\.groupingKey)
            XCTAssertEqual(keys.indices.filter { $0 == 0 || keys[$0] != keys[$0 - 1] }.map { start in keys.filter { $0 == keys[start] }.count }, groups, kinds)
            XCTAssertEqual(messages.indices.filter { if case .message("all", _, _, _, _, _, _, _?, _, _) = messages[$0] { true } else { false } }, [caption], kinds)
        }
        let marked = sent("ppppppppppppp", hidden: [1, 10, 12], silent: true, at: Date(timeIntervalSince1970: 9))
        XCTAssertEqual(marked.indices.filter { marked[$0].attributes.contains { $0 is MediaSpoilerMessageAttribute } }, [1, 10, 12])
        XCTAssertTrue(marked.allSatisfy { $0.attributes.contains { $0 is NotificationInfoMessageAttribute } && $0.attributes.contains { $0 is OutgoingScheduleInfoMessageAttribute } })
    }
}
