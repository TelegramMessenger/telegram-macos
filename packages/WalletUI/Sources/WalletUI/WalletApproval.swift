import Cocoa
import InputDataUI
import LoomCore
import LoomAppKit
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import WalletContext
import WalletEngineFFI

@available(macOS 10.15, *)
public final class WalletApproval {
    static let source = LoomScreenSource.bundled(id: "wallet.tonconnect", bundle: .module)
    private let context: any AccountContextProtocol
    private let environment: WalletUIEnvironment
    public let wallet: WalletContext
    public let connection: WalletContext.TonConnectRequest?
    public let operation: WalletContext.TonConnectOperationRequest?
    public let botName: String?
    private let inputDelay: TimeInterval
    private let showSuccess: Bool
    private let authorize: (@escaping (Result<Void, WalletContext.WalletError>) -> Void) -> Void
    private let cancelled: () -> Void
    private let closed: () -> Void
    private let completion = WalletTonConnectCompletion()
    private var gate = WalletTonConnectInputGate()
    private let gateOwner = NSObject()
    private var processing = false
    private var attached = false
    private weak var modal: LoomScreenModal?
    private weak var preview: LoomScreenController?
    private let changes = ValuePromise<Int>(0, ignoreRepeated: false)
    private let iconRequest = MetaDisposable()
    private var icon: CGImage?
    private static var nextIcon = 0
    private var iconVersion = allocateIconVersion()
    private let transfer = WalletCardSession()
    private var media: WalletHomeLoomMedia?
    let images = LoomImagePipeline()

    static func allocateIconVersion() -> Int {
        nextIcon &+= 1
        return nextIcon
    }

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, wallet: WalletContext, subject: WalletTonConnectSubject, showSuccess: Bool, bot: Peer?, delay: TimeInterval, authorize: @escaping (@escaping (Result<Void, WalletContext.WalletError>) -> Void) -> Void, cancelled: @escaping () -> Void, closed: @escaping () -> Void) {
        self.context = context
        self.environment = environment
        self.wallet = wallet
        self.showSuccess = showSuccess
        self.inputDelay = delay
        self.authorize = authorize
        self.cancelled = cancelled
        self.closed = closed
        botName = bot.map { environment.peerTitle($0, compact: false) }
        switch subject {
        case let .connection(request): (connection, operation) = (request, nil)
        case let .operation(request): (connection, operation) = (nil, request)
        }
        changes.set(iconVersion)
        if connection != nil {
            media = WalletHomeLoomMedia(context: context, environment: environment, stage: WalletCollectablesStage(context: context, walletContext: wallet), receive: { source in
                guard let address = wallet.stateValue.walletAddress, !address.isEmpty else { return }
                LoomScreens.present("wallet.receive", context: context, state: ["address": .string(address)], native: ["environment": environment, "wallet": wallet], source: source)
            }, openCollectible: { _ in })
        }
        transfer.transferInfo = { [weak self] in self?.openPreview() }
        images.register("walletTC:appIcon:") { [weak self] _, _, _, deliver in
            deliver(self?.icon, true)
            return nil
        }
        let image = bot.map { environment.ownerAvatar($0, size: CGSize(width: 88, height: 88), font: .medium(40)) }
            ?? (walletFetchAppIcon(context: context, icon: subject.icon) |> map { $0?.image })
        iconRequest.set((image |> deliverOnMainQueue).start(next: { [weak self] icon in
            guard let self, let icon else { return }
            self.icon = icon
            iconVersion = Self.allocateIconVersion()
            changes.set(iconVersion)
        }))
    }

    deinit {
        iconRequest.dispose()
        guard attached else { return }
        context.window.removeAllHandlers(for: gateOwner)
        closed()
    }

    var analytics: String {
        guard let operation else { return "wallet.ton_connect.connect" }
        return operation.method == .sendTransaction ? "wallet.ton_connect.operation" : "wallet.ton_connect.sign_data"
    }

    var controls: LoomLibraries {
        let controls = LoomLibraries([LoomTelegramLibraries.app])
        controls.bind.app.walletTransfer { [weak self] summary, _ in
            if case let .record(fields) = summary { self?.transfer.show(transfer: fields) }
        }
        controls.bind.app.walletTransferDetails { [weak self] _ in self?.openPreview() }
        return controls
    }

    private func openPreview() {
        guard let modal, preview == nil, operation != nil, let page = LoomScreens.page("wallet.tonconnect.preview", from: modal.screen, state: [:]) else { return }
        _ = page.hostObject("walletApproval") { self }
        preview = page
        modal.push(page, animated: true)
    }

    func attach(to modal: LoomScreenModal) {
        self.modal = modal
        _ = modal.screen.hostObject("walletApproval") { self }
        modal.screen.onEvent = { [weak self] event, _ in
            if event == "rearm" { self?.rearm() }
        }
        attached = true
        rearm()
        guard inputDelay > 0 else { return }
        for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp] {
            context.window.set(mouseHandler: { [weak self] _ in
                self?.inputOpen == false ? .invoked : .invokeNext
            }, with: gateOwner, for: type, priority: .supreme)
        }
    }

    private var inputOpen: Bool { gate.allowsInput(now: ProcessInfo.processInfo.systemUptime) }

    private func rearm() {
        gate.appear(now: ProcessInfo.processInfo.systemUptime, delay: inputDelay)
        updateGate()
    }

    private func updateGate() {
        changes.set(iconVersion)
        let deadline = gate.acceptsInputAfter
        let delay = deadline - ProcessInfo.processInfo.systemUptime
        guard delay > 0 else { return }
        Queue.mainQueue().after(delay) { [weak self] in
            if self?.gate.acceptsInputAfter == deadline { self?.updateGate() }
        }
    }

    public func observe(_ call: LoomCall) -> Signal<(Bool, Bool, Int, Bool), NoError> {
        if let view = call.origin as? LoomView { (media?.cardSession ?? transfer).install(in: view) }
        return changes.get() |> map { [weak self] revision in
            (self?.inputOpen == true, self?.processing == true, revision, self?.icon != nil)
        }
    }

    public func render(_ state: WalletContext.State, owner: String) {
        media?.cardSession.show(balance: state.balance.currentValue, fiatRates: walletFiatRates(state), name: owner, address: state.phase.walletInfo?.address ?? "")
    }

    public func decodeCell(_ schema: String, _ cell: Data, _ testnet: Bool) -> [(String, String, Int)] {
        guard case let .decoded(fields) = decodeTonConnectSignDataCell(schema: schema, cell: cell, testnet: testnet) else { return [] }
        return fields.map { ($0.name, $0.value, Int($0.depth)) }
    }

    public func approve(_ notices: LoomRecord) {
        guard inputOpen else { return }
        let window = context.window
        walletBeginTonConnectApproval(isProcessing: processing, requiresAuthorization: operation != nil, setProcessing: { [weak self] value in
            guard let self else { return }
            processing = value
            changes.set(iconVersion)
        }, approve: authorize, finish: completion.finish, close: { [weak self] in self?.modal?.closeDirectly() }, connectionSucceeded: { [showSuccess, environment] in
            if showSuccess { showWalletNotice("appConnected", notices.dictionary, environment: environment, for: window) }
        }, failure: { [environment] in showWalletNotice("approvalFailed", notices.dictionary, environment: environment, for: window) })
    }

    public func reject() { completion.rejectAndClose(cancelled: cancelled, close: { [weak self] in self?.modal?.closeDirectly() }) }
    func dismiss() { completion.dismiss { [weak self] in self?.modal?.closeDirectly() } }
}
