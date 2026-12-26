import Dispatch
import Foundation
import FocusFilterCore
import FocusFilterInfrastructure

@main
private enum FocusCatalogBenchmark {
    private static let searchTerm = "Unique synthetic match"
    private static let foldersPerAccount = 20
    private static let sampleCount = 5

    private static func catalog(accounts count: Int, chats chatCount: Int) -> FocusFilterCatalog {
        let accounts = (0..<count).map {
            FocusCatalogAccount(id: Int64($0), title: "Account \($0)")
        }
        let chats = (0..<chatCount).map { index in
            let id = FocusChatIdentifier(accountId: Int64(index % count), peerId: Int64(index))
            return FocusCatalogChat(id: id, title: index == chatCount - 1 ? searchTerm : "Chat \(index)",
                                    isArchived: index.isMultiple(of: 5), telegramChatId: Int64(index))
        }
        let folders = accounts.flatMap { account in
            (0..<foldersPerAccount).map { index in
                let id = FocusFolderIdentifier(accountId: account.id, folderId: Int32(index))
                let first = Int(account.id) + index * count
                let members = stride(from: first, to: chatCount, by: foldersPerAccount * count)
                return FocusCatalogFolder(id: id, title: "Folder \(index)", peerIds: Set(members.map { Int64($0) }))
            }
        }
        return FocusFilterCatalog(accounts: accounts, chats: chats, folders: folders)
    }

    private static func elapsedMilliseconds(since start: DispatchTime) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
    }

    private static func measure(accounts: Int, chats: Int, directory: URL) async throws {
        let source = catalog(accounts: accounts, chats: chats)
        let persistence = FocusFilterFilePersistence(directory: directory)
        try persistence.saveCatalog(source)
        let query = FocusChatQuery(catalogProvider: { source }, accessState: { .accessible })
        let expected = source.chats.last!.id.rawValue
        let warmup = try await query.entities(matching: searchTerm)
        precondition(warmup.map(\.id) == [expected])
        var writes: [Double] = []
        var reads: [Double] = []
        var searches: [Double] = []
        for _ in 0..<sampleCount {
            let writeStart = DispatchTime.now()
            try persistence.saveCatalog(source)
            writes.append(elapsedMilliseconds(since: writeStart))

            let readStart = DispatchTime.now()
            let loaded = try persistence.loadCatalog()
            reads.append(elapsedMilliseconds(since: readStart))
            precondition(loaded == source)

            let searchStart = DispatchTime.now()
            let matches = try await query.entities(matching: searchTerm)
            searches.append(elapsedMilliseconds(since: searchStart))
            precondition(matches.map(\.id) == [expected])
        }
        let file = directory.appendingPathComponent("catalog.json")
        let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize!
        let medians = [writes, reads, searches].map { String($0.sorted()[sampleCount / 2]) }
        print(([accounts, chats, source.folders.count, bytes, sampleCount].map { String($0) } + medians).joined(separator: ","))
    }

    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        print("accounts,chats,folders,json_bytes,samples,save_p50_ms,load_p50_ms,search_p50_ms")
        for (accounts, chats) in [(1, 10_000), (4, 100_000)] {
            try await measure(accounts: accounts, chats: chats, directory: directory)
        }
    }
}
