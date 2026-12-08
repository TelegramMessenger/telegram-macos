import LoomCore
import LoomTelegram
@testable import StorageChatsFixture

func storagechatsExamples() -> [ScreenExample] {
    let rows: [(peer: Peer, bytes: Int64)] = [
        (Peer(id: 10, displayTitle: "Ada"), 8_000_000),
        (Peer(id: 20, displayTitle: ""), 0),
        (Peer(id: 30, displayTitle: "Saved Messages"), 8_000_000),
    ]
    return [false, true].map { editing in
        ScreenExample(name: editing ? "selecting" : "chats", events: ["menu": ["10"]]) { _ in
            let libraries = LoomLibraries([LoomTelegramLibraries.storageUsage])
            libraries.implementSource("storageUsage.chats") { _, _, update in
                update(StorageUsageChatsLoomLibrary.chatsRecord(rows: rows, editing: editing, selected: [10], accountPeerId: 10).0)
                return {}
            }
            return libraries
        }
    }
}
