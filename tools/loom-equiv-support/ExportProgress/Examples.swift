import ExportProgressFixture
import Foundation
import LoomCore
import LoomTelegram

private let folder = URL(fileURLWithPath: "/fixture/export")

private func progressExample(_ name: String, peers: [Value]? = nil, state: @escaping () -> Value) -> ScreenExample {
    ScreenExample(name: name, functions: peers.map { ["peers.get": .list($0)] } ?? [:], events: ["primary": []]) { _ in
        let libraries = LoomLibraries([LoomTelegramLibraries.exportProgress])
        libraries.implementSource("exportProgress.state") { _, _, update in
            update(state())
            return {}
        }
        return libraries
    }
}

func chatExportExamples() -> [ScreenExample] {
    let names = FixtureDomain.strings
    let updates: [(String, ChatExportUpdate?)] = [
        ("waiting", nil),
        ("unknown-total", .progress(processed: 0, total: 0, stage: "", media: nil)),
        ("unknown-total-negative", .progress(processed: 3, total: -1, stage: "", media: .init(name: "", progress: -1))),
        ("one", .progress(processed: 1, total: 1, stage: "", media: .init(name: names[2], progress: 1.5))),
        ("fractional", .progress(processed: 3, total: 7, stage: "", media: .init(name: names[3], progress: 0.236))),
        ("over-total", .progress(processed: 20, total: 9, stage: "", media: nil)),
        ("before-zero", .progress(processed: -1, total: 20, stage: "", media: nil)),
        ("encrypting", .encrypting(0.29)),
        ("encrypting-full", .encrypting(1)),
        ("encrypting-under", .encrypting(-0.1)),
        ("completed", .completed(folder, encrypted: true)),
        ("failed", .failed(names[3])),
    ]
    return updates.enumerated().map { i, entry in
        progressExample(entry.0) {
            chatProgressValue(entry.1, title: names[i % names.count], media: i != 0, password: i.isMultiple(of: 2))
        }
    }
}

func accountExportExamples() -> [ScreenExample] {
    let names = FixtureDomain.strings
    let peers: [Value] = (1...4).map { i in
        .record(["id": .string(String(i)), "title": .string(names[i - 1]), "avatar": .string("peer:\(i)")])
    }
    let failures = [chatFailure(3, names[3]), chatFailure(1, ""), chatFailure(4, names[2])]
    func progress(_ current: Int64?, _ stage: String, _ processed: Int, _ total: Int, _ index: Int, _ count: Int,
                  _ media: ChatExportMediaProgress? = nil, _ failed: [FullExportChatFailure] = []) -> FullExportUpdate {
        .progress(.init(stage: stage, chatIndex: index, chatCount: count, currentTitle: "", currentPeer: current.map(PeerEquatable.init),
                        processed: processed, total: total, media: media, failedChats: failed))
    }
    let updates: [(String, FullExportUpdate?)] = [
        ("waiting", nil),
        ("empty-stage", progress(nil, "", 0, 0, 0, 0)),
        ("stage-and-count", progress(nil, names[3], 1, 4, 4, 7)),
        ("stage-without-total", progress(nil, names[2], 3, 0, 1, 3)),
        ("peer-unknown-total", progress(1, "", 3, -1, 0, 0)),
        ("peer-no-messages", progress(2, "", 0, 0, 1, 2)),
        ("peer-and-failures", progress(2, "", 1, 3, 2, 4, .init(name: names[3], progress: 0.29), failures)),
        ("over-total", progress(99, "", 9, 3, 8, 3, .init(name: "", progress: 2))),
        ("encrypting", .encrypting(0.29)),
        ("encrypting-full", .encrypting(1)),
        ("completed", .completed(folder, failedChats: [], encrypted: true)),
        ("one-failure", .completed(folder, failedChats: [failures[0]], encrypted: false)),
        ("many-failures", .completed(folder, failedChats: failures, encrypted: false)),
        ("failure-empty", .failed("")),
        ("failure-rtl", .failed(names[3])),
    ]
    return updates.enumerated().map { i, entry in
        progressExample(entry.0, peers: peers) {
            accountProgressValue(entry.1, media: i != 5, password: i.isMultiple(of: 2))
        }
    }
}
