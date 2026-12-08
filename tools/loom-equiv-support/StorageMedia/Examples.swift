import LoomCore
import LoomTelegram
@testable import StorageMediaFixture

func storagemediaExamples() -> [ScreenExample] {
    func example(_ tag: StorageUsageCollection, _ media: [Any?], editing: Bool) -> ScreenExample {
        let messages = media.enumerated().map { Message(id: $0.offset + 1, anyMedia: $0.element) }
        let sizes = Dictionary(uniqueKeysWithValues: messages.map { ($0.id, Int64($0.id * 12000)) })
        let state = StorageUsageUIState(messages: messages, msgSizes: sizes, selectedMessages: [1])
        return ScreenExample(name: "\(tag.rawValue)-\(editing)", state: ["tab": .string(tag.rawValue)],
                             functions: ["media.audio": ["id": "message.1", "playing": true]]) { log in
            let context = FixtureContext()
            let libraries = LoomLibraries([LoomTelegramLibraries.storageMedia])
            libraries.implementSource("storageMedia.items") { _, _, update in
                let items = StorageUsageMediaListLoomLibrary.makeItems(state, tag: tag, context: context)
                if tag == .files {
                    let names = ["report.pdf", "", log.environment.localized("StorageUsage.Media.File"),
                                 log.environment.localized("StorageUsage.Media.Photo"), log.environment.localized("StorageUsage.Media.Video"),
                                 log.environment.localized("StorageUsage.Media.File")]
                    for item in items {
                        let thumbnail = StorageUsageMediaListLoomLibrary.thumbnail(item, context: context)
                        if thumbnail?.fileName != names[item.message.id - 1] { log.failure = "Thumbnail filename for message \(item.message.id)" }
                    }
                }
                update(.record(["ready": true, "editing": .bool(editing), "items": .list(items.map { .record($0.record) })]))
                return {}
            }
            return libraries
        }
    }
    return [false, true].flatMap { editing in
        [
            example(.media, [TelegramMediaImage(), TelegramMediaFile(isAnimated: true, isVideo: true), TelegramMediaFile(isVideo: true)], editing: editing),
            example(.files, [TelegramMediaFile(fileName: "report.pdf"), TelegramMediaFile(fileName: ""), TelegramMediaFile(),
                             TelegramMediaImage(), TelegramMediaFile(isVideo: true, fileName: "movie.mov"), nil], editing: editing),
            example(.music, [TelegramMediaFile(isMusic: true, isVoice: true, musicText: ("Title", "Artist")), TelegramMediaFile(isMusic: true)], editing: editing),
            example(.voice, [TelegramMediaFile(isInstantVideo: true, isVoice: true), TelegramMediaFile(isVoice: true), TelegramMediaFile(isInstantVideo: true)], editing: editing),
        ]
    }
}
