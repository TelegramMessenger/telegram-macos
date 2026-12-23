import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import Postbox
import TelegramCore
import WalletContext
@testable import WalletUI

@available(macOS 10.15, *)
struct RecipientFixture {
    var address = ""
    var recentPeers: [EnginePeer] = [], localSearchResults: [EnginePeer] = []
    var resolved: WalletContext.ResolvedTransferRecipient?
}

@available(macOS 10.15, *)
struct WalletRecipientTestTree {
    private static let document = Result {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { root.deleteLastPathComponent() }
        let folder = root.appendingPathComponent("Sources/WalletUI/Loom")
        let source = try String(contentsOf: folder.appendingPathComponent("wallet.recipient.loom"), encoding: .utf8)
        return try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app, modules: LoomScreenBuild.moduleFiles(root: folder)).encoded())
    }

    let ids: [String]
    let texts: [String]

    var peers: [PeerId] {
        return ids.filter { $0.hasPrefix("peer.") }.compactMap { Int64($0.dropFirst(5)) }.map { PeerId($0) }
    }

    init(_ state: RecipientFixture, query: String? = nil, strings: [String: String] = [:]) throws {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("payments.transferAddress") { args in normalizedWalletAddress(args[0].text).map(Value.string) ?? .null }
        libraries.implementSource("payments.walletRecipients") { _, _, update in
            func records(_ peers: [EnginePeer]) -> Value { .list(peers.map { ["id": .string(String($0.id.toInt64())), "title": "Peer"] }) }
            update(["address": .string(state.address), "recent": records(state.recentPeers), "local": records(state.localSearchResults), "remote": [],
                    "recipient": state.resolved.map { ["address": .string($0.address)] } ?? .null])
            return {}
        }
        let text = Value.string(query ?? state.address)
        let runtime = LoomRuntime(document: try Self.document.get(), initialState: ["address": text, "query": text, "showAll": true], libraries: libraries, trust: .app)
        runtime.environment = DefaultEnvironment(strings: strings)
        runtime.activateSources()
        _ = runtime.flush()
        var ids: [String] = []
        var texts: [String] = []
        runtime.root.forEachDescendant { element in
            if !element.style.id.isEmpty { ids.append(element.style.id) }
            if element.kind == .text { texts.append(element.style.text) }
        }
        self.ids = ids
        self.texts = texts
    }
}
