import Foundation
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import WalletContext

@available(macOS 10.15, *)
public protocol LoomWalletApproval: AnyObject {
    var wallet: WalletContext { get }
    var connection: WalletContext.TonConnectRequest? { get }
    var operation: WalletContext.TonConnectOperationRequest? { get }
    var botName: String? { get }
    func observe(_ call: LoomCall) -> Signal<(Bool, Bool, Int, Bool), NoError>
    func render(_ state: WalletContext.State, owner: String)
    func decodeCell(_ schema: String, _ cell: Data, _ testnet: Bool) -> [(String, String, Int)]
    func approve(_ notices: LoomRecord)
    func reject()
}

@available(macOS 10.15, *)
extension LoomAppDataAccountBackend {
    func walletRequest(_ request: any LoomWalletApproval, call: LoomCall, emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        var fields: LoomRecord = ["ready": true, "botName": .optionalString(request.botName)]
        if let connection = request.connection {
            fields["kind"] = "connection"
            fields["applicationName"] = .string(connection.applicationName)
            fields["domain"] = .string(connection.domain)
            fields["permissions"] = .list(connection.permissions.map {
                switch $0 {
                case .address: return ["kind": "address"]
                case let .proof(domain): return ["kind": "proof", "domain": .string(domain)]
                }
            })
        } else if let operation = request.operation {
            fields["kind"] = "operation"
            fields["applicationName"] = .string(operation.applicationName)
            fields["domain"] = .string(operation.domain)
            fields["signing"] = Self.signingPayload(operation, decode: request.decodeCell)
            fields["feeNanograms"] = .optionalString(operation.feeNanograms)
            fields["messages"] = .list(operation.messages.map(Self.transferMessage))
            fields["actions"] = .list(operation.actions.map(Self.transferAction))
        } else { return {} }
        let owner = engine.data.subscribe(EngineItem.Peer.Peer(id: engine.account.peerId))
        let state = combineLatest(queue: .mainQueue(), request.wallet.state, owner, request.observe(call))
        return state.start(next: { [weak request] wallet, peer, status in
            var record = fields
            record["inputOpen"] = .bool(status.0)
            record["processing"] = .bool(status.1)
            record["iconVersion"] = .int(status.2)
            record["iconLoaded"] = .bool(status.3)
            if request?.operation != nil {
                if case let .wallet(info) = wallet.phase {
                    record["walletAddress"] = .optionalString(WalletContext.transferAddress(from: info.address))
                } else { record["walletAddress"] = .null }
                record["fiatRate"] = wallet.fiat.selectedRate.map { .double($0.unitsPerGram) } ?? .null
                record["fiatSymbol"] = .string(wallet.fiat.selectedCurrency.symbol)
            }
            emit(LoomAppDataUpdate(.record(record)))
            request?.render(wallet, owner: peer.map { LoomTelegramReadHooks.current.peerDisplayTitle($0._asPeer()) } ?? "")
        }).dispose
    }

    private static func signingPayload(_ request: WalletContext.TonConnectOperationRequest, decode: (String, Data, Bool) -> [(String, String, Int)]) -> Value {
        let binary: Value = ["kind": "binary"]
        switch request.method {
        case .sendTransaction: return .null
        case .signMessage: return ["kind": "message", "validUntil": request.validUntil.flatMap { Int(exactly: $0) }.map(Value.int) ?? .null]
        case .signData:
            guard let data = request.signData else { return binary }
            switch data.payload {
            case .binary: return binary
            case let .text(text): return ["kind": "text", "text": .string(text)]
            case let .cell(schema, boc):
                let fields = decode(schema, boc, data.network == "-3")
                guard !fields.isEmpty else { return binary }
                return ["kind": "cell", "fields": .list(fields.map { ["name": .string($0.0), "value": .string($0.1), "depth": .int($0.2)] })]
            }
        }
    }

    private static func transferMessage(_ message: WalletContext.TonConnectOperationRequest.Message) -> Value {
        let kind: String, payload: String?
        switch message.payload {
        case .empty: (kind, payload) = ("empty", nil)
        case let .comment(text): (kind, payload) = ("comment", text)
        case let .raw(boc): (kind, payload) = ("raw", boc)
        }
        return ["id": .string(message.id), "rawDestination": .string(message.destination),
                "destination": .string(WalletContext.transferAddress(from: message.destination) ?? message.destination),
                "amountNanograms": .string(message.amountNanograms), "stateInit": .optionalString(message.stateInit),
                "payloadKind": .string(kind), "payload": .optionalString(payload)]
    }

    private static func transferAction(_ action: WalletContext.TonConnectOperationRequest.Action) -> Value {
        let details = (try? JSONSerialization.jsonObject(with: Data(action.detailsJson.utf8))) as? [String: Any]
        func address(_ value: String?) -> Value { .optionalString(value.flatMap { WalletContext.transferAddress(from: $0) }) }
        return ["id": .string(action.id), "kind": .string(action.kind), "succeeded": .bool(action.succeeded),
                "source": address(details?["source"] as? String), "destination": address(details?["destination"] as? String),
                "account": address(action.accounts.first), "amountNanograms": .optionalString(details?["value"] as? String),
                "comment": .optionalString(details?["comment"] as? String)]
    }
}
