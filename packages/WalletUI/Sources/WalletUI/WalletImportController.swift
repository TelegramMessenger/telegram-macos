import Foundation
import PlatformServices
import TelegramContext
import InputDataUI
import WalletContext
import LoomCore
import LoomUI
import LoomTelegram

enum WalletImportMode: Equatable {
    case importWallet
    case enterRecoveryPhrase
    case enableBackup(expectedAddress: String)
    case verify([String], keyRotation: Bool, allowsRepeatedCompletion: Bool = false)
}

@available(macOS 10.15, *)
extension WalletImportMode {
    func verification(context: any AccountContextProtocol, wallet: WalletContext,
                      verified: @escaping (PlatformWindow, LoomSpinnerBinding, @escaping () -> Void) -> Void) -> (LoomScreenController) -> Void {
        weak var current: LoomScreenController?
        return { screen in
            guard current == nil, let modal = screen.hostModal, modal.currentPage === screen else { return }
            let onVerified: (LoomSpinnerBinding) -> Void = { [weak modal] progress in
                guard let modal, let current, modal.currentPage === current else { return }
                verified(walletUIWindow(context, current), progress) { [weak modal] in modal?.closeDirectly() }
            }
            guard let page = LoomScreens.controller("wallet.import", context: context, state: ["backupVerification": true], native: ["wallet": wallet, "mode": self, "verify": onVerified], onClose: { current = nil }) as? LoomScreenController else { return }
            page.libraries?.bindAction("app.cancelSecret") { [weak modal, weak page] _ in
                guard let modal, let page, modal.currentPage === page else { return }
                modal.closeDirectly()
            }
            current = page
            screen.pushPage(page, event: "")
        }
    }
}
