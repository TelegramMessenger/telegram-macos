import Foundation; import PlatformServices
import TelegramContext
import Postbox
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import WalletContext

func walletLoomEnvironment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
    return base.derived {
        var context = base.refresh()
        context.theme.colors["accent"] = walletClassicAccent.cgColor
        if #available(macOS 10.15, *) { WalletCardAssets.install(in: &context.theme) }
        return context
    }
}

extension LoomCall {
    var walletScreen: LoomScreenController? {
        (origin as? PlatformHost).flatMap { LoomScreenController.owner(of: $0) }
    }
}

@available(macOS 10.15, *)
extension WalletContext.Phase {

    var walletInfo: WalletContext.WalletInfo? {
        if case let .wallet(info) = self { return info }
        return nil
    }
}

final class WalletLoomPublisher {
    private var subscribers: [Int: (Value) -> Void] = [:]
    private var nextId = 0

    var isEmpty: Bool { subscribers.isEmpty }

    func subscribe(initial: Value, _ update: @escaping (Value) -> Void, onEmpty: (() -> Void)? = nil) -> () -> Void {
        let id = nextId
        nextId += 1
        subscribers[id] = update
        update(initial)
        return { [weak self] in
            guard let self else { return }
            self.subscribers[id] = nil
            if self.subscribers.isEmpty {
                onEmpty?()
            }
        }
    }

    func send(_ value: Value) {
        for update in subscribers.values {
            update(value)
        }
    }
}

@available(macOS 10.15, *)
extension LoomLibraries {
    static func walletNavigation(context: any AccountContextProtocol, environment: WalletUIEnvironment, wallet: WalletContext, peer: Peer, media: WalletCardMedia) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.app])
        libraries.bind.app.openWallet { _ in showWallet(context: context, environment: environment, walletContext: wallet, for: context.window) }
        libraries.bind.app.walletSend { _ in showWalletSendMoney(context: context, environment: environment, walletContext: wallet, peer: peer) }
        libraries.bind.app.walletReceive { _ in
            guard let address = media.address, !address.isEmpty else { return }
            LoomScreens.present("wallet.receive", context: context, state: ["address": .string(address), "isOwnWallet": .bool(peer.id == context.peerId)], native: ["environment": environment, "wallet": wallet])
        }
        return libraries
    }
}
