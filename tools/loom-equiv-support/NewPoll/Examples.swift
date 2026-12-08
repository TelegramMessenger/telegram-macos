import Foundation
import LoomCore
import LoomTelegram
@testable import NewPollFixture

func newPollExamples() -> [ScreenExample] {
    func sample(_ name: String, quiz: Bool? = nil, channel: Bool? = nil, premium: Bool = false,
                existing: [String]? = nil, limit: Int32? = nil, media: [String: NewPollMedia] = [:],
                uploading: Set<String> = [], stickerOwner: Bool = true, typedAnswer: String? = nil, draft: [String: Value] = [:]) -> ScreenExample {
        let source = existing.map { NewPollSource.addOption(1, $0) } ?? .new
        let interaction = Interaction(pollContext: Context(appConfiguration: Configuration(limit: limit), isPremium: premium),
                                      pollMainPeer: channel.map(Peer.init), mediaBySlot: media, uploadingSlots: uploading,
                                      stickerOwner: stickerOwner ? LoomStickerFiles() : nil)
        let screen = NewPollLoomLibrary.make(chatInteraction: interaction, isQuiz: quiz, source: source)
        let field = existing == nil ? "question" : "opt_1"
        return ScreenExample(name: name, state: screen.state.merging(draft) { _, value in value },
                             events: ["primary": [], "returnPressed": [], "key": ["delete"], "close": [],
                                      "fieldInput": [.string(field), "\nA😀\n\n\nB", .list([])],
                                      "attachPicked": ["delete"], "emojiPicked": ["opt_1", "😀", "42"]],
                             observedSlots: ["titleKey", "button", "mode", "options", "nextOptionId"]) { _ in
            let libraries = screen.libraries.merged(with: LoomLibraries([LoomTelegramLibraries.account]))
            libraries.implementSource("account.isPremium") { _, call, update in
                update(.bool(premium))
                if let typedAnswer {
                    call.send("fieldInput", ["opt_1", .string(typedAnswer), .list([.record(["type": "bold", "offset": 0, "length": 1])])])
                }
                return {}
            }
            libraries.implement("newPoll.focusedOption") { args in
                args.first?.asList?.contains("opt_2") == true ? "opt_2" : ""
            }
            return libraries
        }
    }

    let long = FixtureDomain.strings[2]
    let rtl = FixtureDomain.strings[3]
    let options: [Value] = [rtl, long, ""].enumerated().map { index, text in
        .record(["id": .string("opt_\(index + 1)"), "text": .string(text), "entities": .list([]), "selected": .bool(index == 0)])
    }
    return [
        sample("empty-no-peer"),
        sample("empty-options-unknown-mode", limit: -1,
               draft: ["options": .list([]), "mode": "unknown", "question": " ", "limitDuration": true, "deadlineTimeout": 5401]),
        sample("fixed-poll-channel", quiz: false, channel: true, limit: 1,
               media: ["description": .init(media: nil), "opt_1": .init(media: TelegramMediaFile(), thumbnail: true),
                       "opt_2": .init(media: nil, thumbnail: true)]),
        sample("fixed-quiz-upload", quiz: true, channel: false, premium: true,
               media: ["description": .init(media: "photo"), "solution": .init(media: TelegramMediaFile(isVideo: true)),
                       "opt_1": .init(media: TelegramMediaFile(isAnimatedSticker: true, isVideo: true))],
               uploading: ["description", "opt_1", "solution"]),
        sample("draft-many-selected", channel: true, limit: 3,
               media: ["opt_1": .init(media: TelegramMediaFile(immediateThumbnailData: Data())),
                       "opt_2": .init(media: TelegramMediaFile(previewRepresentations: [1])),
                       "opt_3": .init(media: TelegramMediaFile()), "description": .init(media: "map", thumbnail: true),
                       "solution": .init(media: TelegramMediaFile(isVideoSticker: true))],
               stickerOwner: false, draft: ["question": .string(long), "mode": "quiz", "options": .list(options), "nextOptionId": 4]),
        sample("add-empty", existing: []),
        sample("add-one", quiz: false, channel: false, existing: [rtl], limit: 0,
               media: ["opt_1": .init(media: TelegramMediaFile(isSticker: true))]),
        sample("add-many-duplicate-and-rtl", quiz: true, channel: true, premium: true, existing: [long, rtl, "", rtl], typedAnswer: rtl),
    ]
}
