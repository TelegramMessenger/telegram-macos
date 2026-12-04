import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
@testable import WalletUI

@available(macOS 10.15, *)
struct WalletRecipientTestTree {
    private static let document = Result {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("Sources/WalletUI/Loom/wallet.recipient.loom"), encoding: .utf8)
        return try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app).encoded())
    }

    let ids: [String]
    let texts: [String]

    init(_ state: WalletRecipientState, query: String? = nil, strings: [String: String] = [:]) throws {
        let libraries = LoomTelegramLibraries.registry()
        WalletRecipientLoomLibrary.implementPure(libraries, depositAddress: { nil })
        libraries.implementSource("walletRecipient.state") { _, _, update in
            update(WalletRecipientLoomLibrary.record(state))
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
