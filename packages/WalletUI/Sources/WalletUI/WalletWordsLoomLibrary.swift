import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import InputDataUI
import WalletContext
import IOKit.pwr_mgt
import Localization
import LoomCore
import LoomTelegram
import LoomUI

@available(macOS 10.15, *)
final class WalletPhraseCheck {
    private let context: any AccountContextProtocol
    private let environment: WalletUIEnvironment
    private let walletContext: WalletContext
    private let words: [String]
    private let keyRotation: Bool
    private let onVerified: (Window, @escaping () -> Void) -> Void
    private let dismissed: (() -> Void)?
    private weak var modal: LoomModalController?
    private weak var verificationPage: LoomScreenController?

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, words: [String], keyRotation: Bool, onVerified: @escaping (Window, @escaping () -> Void) -> Void, dismissed: (() -> Void)?) {
        self.context = context
        self.environment = environment
        self.walletContext = walletContext
        self.words = words
        self.keyRotation = keyRotation
        self.onVerified = onVerified
        self.dismissed = dismissed
    }

    deinit {
        dismissed?()
    }

    func push(from origin: AnyObject?) {
        guard verificationPage == nil, let view = origin as? NSView, let screen = LoomScreenController.owner(of: view),
              let modal = screen.hostModal as? LoomModalController, modal.currentPage === screen else { return }
        guard let page = walletImportScreen(context: context, environment: environment, walletContext: walletContext,
                                            mode: .verify(words, keyRotation: keyRotation, allowsRepeatedCompletion: true),
                                            onImported: {}, onVerified: { [weak self] in
            guard let self, let modal = self.modal, let page = self.verificationPage, modal.currentPage === page else { return }
            self.onVerified(walletUIWindow(self.context, page)) { [weak modal] in modal?.closeDirectly() }
        }, onClose: { [weak self] in
            self?.verificationPage = nil
        }) else { return }
        page.set("backupVerification", .bool(true))
        let cancelBackup = LoomLibraries([LoomTelegramLibraries.wallet])
        cancelBackup.implementAction("wallet.cancelBackup") { [weak self, weak page, weak modal] _, _ in
            guard let self, let page, let modal, modal.currentPage === page else { return }
            self.environment.verifyAlert(for: walletUIWindow(self.context, page), header: L.wallet.wordsControllerCancelDisablingTitle,
                                         information: L.wallet.wordsControllerCancelDisablingInfo, ok: L.wallet.wordsControllerCancelDisabling,
                                         cancel: L.wallet.wordsControllerContinue, successHandler: { [weak page, weak modal] _ in
                guard let page, let modal, modal.currentPage === page else { return }
                modal.closeDirectly()
            })
        }
        page.libraries = page.libraries.map { $0.merged(with: cancelBackup) } ?? cancelBackup
        page.leftModalHeader = ModalHeaderData(image: theme.icons.chatNavigationBack, handler: { [weak modal] in
            modal?.pop(animated: true)
        }, isCloseButton: false)
        self.modal = modal
        verificationPage = page
        modal.push(page, animated: true)
    }
}

@available(macOS 10.15, *)
func installWalletRevealWords(on libraries: LoomLibraries, words: [String]) {
    libraries.implementSource("wallet.revealWords") { _, call, update in
        let view = call.origin as? LoomView
        for (index, word) in words.enumerated() {
            view?.setSecretText(word, for: "wallet.word.\(index)")
        }
        update(.int(words.count))
        return { [weak view] in
            for index in words.indices {
                view?.setSecretText(nil, for: "wallet.word.\(index)")
            }
        }
    }
}

@available(macOS 10.15, *)
func walletWordsLoomLibrary(context: any AccountContextProtocol, environment: WalletUIEnvironment, words: [String], check: WalletPhraseCheck?) -> LoomLibraries {
    let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
    func window(_ call: LoomCall) -> Window {
        walletUIWindow(context, (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) })
    }
    libraries.implementAction("wallet.alert") { args, call in
        environment.alert(for: window(call), header: args[0].text, info: args[1].text, ok: args[2].text)
    }
    libraries.implementAction("wallet.confirm") { args, call in
        let event = args[0].text
        environment.verifyAlert(for: window(call), header: args[1].text, information: args[2].text, ok: args[3].text, cancel: args[4].text, successHandler: { _ in
            call.send(event, [])
        })
    }
    libraries.implementAction("wallet.verifyPhrase") { _, call in
        check?.push(from: call.origin)
    }
    installWalletRevealWords(on: libraries, words: words)
    libraries.implementSource("wallet.keepDisplayAwake") { _, _, update in
        var assertion: IOPMAssertionID = 0
        let held = IOPMAssertionCreateWithName(kIOPMAssertionTypeNoDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Wallet Secret Phrase" as CFString, &assertion) == kIOReturnSuccess
        update(.bool(held))
        return {
            if held {
                _ = IOPMAssertionRelease(assertion)
            }
        }
    }
    libraries.implementSource("wallet.lockedOrHidden") { args, call, update in
        let event = args.first?.text ?? ""
        update(.bool(false))
        var fired = false
        let fire: () -> Void = {
            guard !fired else { return }
            fired = true
            update(.bool(true))
            if !event.isEmpty {
                call.send(event, [])
            }
        }
        let token = NotificationCenter.default.addObserver(forName: NSApplication.didHideNotification, object: nil, queue: .main, using: { _ in
            fire()
        })
        let lock = ((AppActions.perform(.walletAppPasslock, context) ?? .single(false)) |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { _ in
            fire()
        })
        return {
            NotificationCenter.default.removeObserver(token)
            lock.dispose()
        }
    }
    return libraries
}
