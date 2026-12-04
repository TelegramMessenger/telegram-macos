import Foundation
import LoomCore

struct FixtureAppearance {
    let locale: Locale
}

let appAppearance = FixtureAppearance(locale: Locale(identifier: "en_US"))

enum WalletContext {
    enum Permission {
        case address
        case proof(String)
    }
    struct Connection {
        let applicationName: String
        let permissions: [Permission]
    }
    struct Message {
        let destination: String
        let amountNanograms: String
    }
    enum Method { case sendTransaction, signData, signMessage }
    struct TonConnectOperationRequest {
        let messages: [Message]
        let signing: WalletTransferPresentation.SigningContent?
        let items: [WalletTransferPresentation.PreviewItem]
        let method: Method
        let validUntil: Int?
        let feeNanograms: String?
    }
    struct State {
        enum Currency {
            case usd
            var symbol: String { "$" }
        }
        struct Rate { let unitsPerGram: Double }
        struct Fiat {
            let selectedRate: Rate?
            let selectedCurrency = Currency.usd
        }
        let fiat: Fiat
    }
    static func transferAddress(from address: String) -> String? { nil }
}

enum Subject {
    case connection(WalletContext.Connection)
    case operation(WalletContext.TonConnectOperationRequest)

    var domain: String { "example.test" }
}

struct WalletTonConnectLoomSession {
    let subject: Subject
    let isSigning: Bool
    let inputOpen: Bool
    struct Environment {
        func peerTitle(_ name: String, compact: Bool) -> String { name }
    }
    let environment = Environment()
    var requestingBot: String?
    var requestingBotName: String? { requestingBot }
    var processing = false
    var iconVersion = 0
    var walletState: WalletContext.State? = nil
}
