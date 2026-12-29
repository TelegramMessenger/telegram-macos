import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import WalletContext
import XCTest
@testable import WalletUI

func walletTestRepositoryRoot() -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
}

enum WalletSendInputMode: String {
    case gram
    case fiat
}

struct WalletAmountParser {
    private let runtime: LoomRustSession

    init() throws {
        let folder = walletTestRepositoryRoot().appendingPathComponent("packages/WalletUI/Sources/WalletUI/Loom").resolvingSymlinksInPath()
        let source = """
        import "./wallet.send.amount.loom"
        state result = nil
        on convert(input, mode, rate, sep) { result = amountNanograms(input, mode, rate, sep) }
        Group {}
        """
        let libraries = LoomTelegramLibraries.registry()
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app,
                                                modules: LoomScreenBuild.moduleFiles(root: folder), sourceID: folder.appendingPathComponent("parser.loom").path)
        runtime = LoomRustSession(document: document, libraries: libraries, trust: .app)
    }

    func nanograms(text: String, mode: WalletSendInputMode, rate: Double?, decimalSeparator: String) -> Int64? {
        XCTAssertTrue(runtime.handle("convert", [.string(text), .string(mode.rawValue), rate.map(Value.double) ?? .null, .string(decimalSeparator)]))
        return runtime.value(of: "result")?.asInt.map(Int64.init)
    }
}

@available(macOS 10.15, *)
func walletAuthorizationErrorMessage(_ error: WalletContext.WalletError) -> (title: String, text: String)? {
    guard case let .record(message) = walletNoticeRecord("resolve", ["error", .record(LoomRecord(walletErrorFields(error)))]) else { return nil }
    return (message["title"]?.text ?? "", message["text"]?.text ?? "")
}
