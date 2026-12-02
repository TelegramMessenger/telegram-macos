import Cocoa
import TGUIKit
import TelegramContext
import InputDataUI
import WalletContext
import LoomCore

@available(macOS 10.15, *)
private func makeWordsModal(context: any AccountContextProtocol, environment: WalletUIEnvironment, words: [String], replacement: Bool, backup: Bool, closeOnLock: Bool, check: WalletPhraseCheck?) -> LoomModalController? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let loomEnvironment = walletLoomEnvironment(base)
    let buttonTitle = backup ? "Wallet.WordsController.Continue" : "Wallet.WordsController.Done"
    return LoomScreens.make(.bundled(id: "wallet.words", bundle: .module), environment: loomEnvironment, account: context,
                            buttonTitle: loomEnvironment.context.localize(buttonTitle),
                            state: [
                                "button": .record(["title": .string(buttonTitle), "enabled": .bool(true)]),
                                "replacement": .bool(replacement),
                                "backup": .bool(backup),
                                "closeOnLock": .bool(closeOnLock),
                            ],
                            libraries: walletWordsLoomLibrary(context: context, environment: environment, words: words, check: check),
                            modal: { WalletRecoveryLoomModalController($0, modalInteractions: $1, size: $2) },
                            buttonTheme: { walletModalTheme }) as? LoomModalController
}

@available(macOS 10.15, *)
public func WalletWordsController(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, words: [String], dismissOnBackgroundOrLock: Bool = false) -> ModalViewController? {
    return makeWordsModal(context: context, environment: environment, words: words, replacement: false, backup: false, closeOnLock: dismissOnBackgroundOrLock, check: nil)
}

@available(macOS 10.15, *)
public func WalletBackupDisableWordsController(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, words: [String], updateSecretPhrase: Bool, onVerified: @escaping (Window, @escaping () -> Void) -> Void, dismissed: (() -> Void)? = nil) -> (controller: ModalViewController, dismiss: () -> Void)? {
    let check = WalletPhraseCheck(context: context, environment: environment, walletContext: walletContext, words: words, keyRotation: updateSecretPhrase, onVerified: onVerified, dismissed: dismissed)
    guard let modal = makeWordsModal(context: context, environment: environment, words: words, replacement: updateSecretPhrase, backup: true, closeOnLock: false, check: check) else {
        return nil
    }
    return (modal, { [weak modal] in
        modal?.closeDirectly()
    })
}
