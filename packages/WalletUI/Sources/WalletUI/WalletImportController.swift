import Cocoa
import TGUIKit
import TelegramContext
import InputDataUI
import WalletContext
import LoomCore
import LoomUI

public enum WalletImportMode: Equatable {
    case importWallet
    case enterRecoveryPhrase
    case enableBackup(expectedAddress: String)
    case verify([String], keyRotation: Bool, allowsRepeatedCompletion: Bool = false)
}

final class WalletRecoveryLoomModalController: WalletLoomModalController {
    override var usesActivePageChrome: Bool { true }
    override var headerContentInset: CGFloat { 56 }
}

@available(macOS 10.15, *)
final class WalletImportLoomScreenController: LoomScreenController {
    var suggestionsChanged: ((Int?) -> Void)?

    private var responderObservation: NSKeyValueObservation?
    private var visible = false
    private var publishedInsets: (top: CGFloat, bottom: CGFloat)?

    override func viewDidLoad() {
        super.viewDidLoad()
        let update = loomView?.onUpdate
        loomView?.onUpdate = { [weak self] metrics in
            update?(metrics)
            self?.publishInsets()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        visible = true
        if let window = view.window {
            responderObservation = window.observe(\.firstResponder, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async { [weak self] in self?.updateFocusedWord() }
            }
        }
        updateFocusedWord()
    }

    override func viewWillDisappear(_ animated: Bool) {
        visible = false
        responderObservation = nil
        suggestionsChanged?(nil)
        super.viewWillDisappear(animated)
    }

    private var focusedWord: Int? {
        guard let field = loomView?.focusedFieldId, field.hasPrefix("word_") else { return nil }
        return Int(field.dropFirst("word_".count))
    }

    private func updateFocusedWord() {
        guard visible else { return }
        suggestionsChanged?(focusedWord)
    }

    private func publishInsets() {
        guard let scroll = loomView?.firstScroll() else { return }
        let insets = (top: scroll.contentInsetTop, bottom: scroll.contentInsetBottom)
        guard publishedInsets?.top != insets.top || publishedInsets?.bottom != insets.bottom else { return }
        publishedInsets = insets
        DispatchQueue.main.async { [weak self] in
            self?.handle("insetsChanged", [.double(Double(insets.top)), .double(Double(insets.bottom))])
        }
    }
}

@available(macOS 10.15, *)
func walletImportScreen(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, mode: WalletImportMode, onImported: @escaping () -> Void, onVerified: (() -> Void)?, onClose: (() -> Void)?) -> WalletImportLoomScreenController? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let made = WalletImportLoomLibrary.make(context: context, environment: environment, walletContext: walletContext, mode: mode, onImported: onImported, onVerified: onVerified)
    guard let screen = try? WalletImportLoomScreenController(.bundled(id: "wallet.import", bundle: .module), environment: walletLoomEnvironment(base)) else { return nil }
    screen.account = context
    screen.media = (context as? LoomUIContextProviding)?.loomMedia
    screen.libraries = made.libraries
    screen.analyticsScreen = made.analytics
    screen.suggestionsChanged = made.refreshSuggestions
    screen.onResult = { result in
        if result.asString == "imported" { onImported() }
    }
    screen.onClose = onClose
    return screen
}

@available(macOS 10.15, *)
func walletImportModal(_ screen: WalletImportLoomScreenController, mode: WalletImportMode) -> WalletRecoveryLoomModalController {
    let interactions = ModalInteractions(acceptTitle: WalletImportLoomLibrary.buttonTitle(for: mode), accept: { [weak screen] in
        screen?.handle("primary")
    }, singleButton: true, customTheme: { walletModalTheme })
    let modal = WalletRecoveryLoomModalController(screen, modalInteractions: interactions, size: NSMakeSize(360, 300))
    if screen.meta["closeButton"]?.isTruthy == true {
        modal.installCloseButton()
    }
    return modal
}

@available(macOS 10.15, *)
public func WalletImportController(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, mode: WalletImportMode = .importWallet, onImported: @escaping () -> Void, onVerified: (() -> Void)? = nil, onClose: (() -> Void)? = nil) -> ModalViewController? {
    guard let screen = walletImportScreen(context: context, environment: environment, walletContext: walletContext, mode: mode, onImported: onImported, onVerified: onVerified, onClose: onClose) else { return nil }
    return walletImportModal(screen, mode: mode)
}
