import CurrencyFormat
import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import Localization
@testable import WalletUI

@available(macOS 10.15, *)
final class WalletHomeTestRow {
    private final class Strings: LoomEnvironment {
        func localized(_ key: String) -> String { translate(key: key, []) }

        func formatted(_ key: String, _ args: [Value]) -> String? { translate(key: key, args.map(\.text)) }
    }

    private static let document: Document? = {
        let folder = walletTestRepositoryRoot().appendingPathComponent("packages/WalletUI/Sources/WalletUI/Loom").resolvingSymlinksInPath()
        let source = """
        import "./wallet.home.transaction.loom"
        state result = [:]
        on resolve(d) { result = homeTransaction([...d, "transferState": homeTransferState(d.transfer, d.collectible != nil, true)]) }
        on observe(transfer, tx, place, now) { result = ["kept": observedTransfer(transfer, tx, place, now)] }
        on lists(tx) { result = ["lists": map(homeHistory(tx, []), row => row.raw.tx)] }
        on shows(tx) { result = ["shows": showsTransfer(tx)] }
        on flies(tx, missing) { result = ["flies": transferFlies(tx, missing)] }
        Group {}
        """
        return try? LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app,
                                         modules: LoomScreenBuild.moduleFiles(root: folder), sourceID: folder.appendingPathComponent("wallet.home.test.row.loom").path)
    }()

    private let strings = Strings()
    private lazy var runtime = Self.document.map { LoomRustSession(document: $0, environment: strings, libraries: LoomTelegramLibraries.registry(), trust: .app) }

    func resolve(_ input: LoomRecord) -> LoomRecord? {
        evaluate("resolve", [.record(input)])
    }

    func evaluate(_ name: String, _ arguments: [Value]) -> LoomRecord? {
        guard let runtime, runtime.handle(name, arguments), case let .record(fields)? = runtime.value(of: "result") else { return nil }
        return fields
    }
}
