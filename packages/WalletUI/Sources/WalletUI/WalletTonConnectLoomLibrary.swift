import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import Localization
import TelegramContext
import TelegramTheme
import InputDataUI
import WalletContext
import CurrencyFormat
import LoomCore
import LoomUI
import LoomTelegram

@available(macOS 10.15, *)
final class WalletTonConnectLoomModalController: WalletLoomModalController {
    var session: WalletTonConnectLoomSession? {
        didSet {
            onRootAppear = { [weak current = session] in current?.didAppear() }
        }
    }
    var onRootAppear: (() -> Void)?

    override var headerContentInset: CGFloat { 56 }

    override var modalHeader: (left: ModalHeaderData?, center: ModalHeaderData?, right: ModalHeaderData?)? {
        let base = super.modalHeader
        guard let header = base, currentPage === screen, let session, session.showsRootHeaderIcon else { return base }
        return (header.left, header.center, session.headerIcon)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        onRootAppear?()
    }

    override func pop(animated: Bool) {
        let hadPage = currentPage !== screen
        super.pop(animated: animated)
        if hadPage, currentPage === screen {
            onRootAppear?()
        }
    }
}

@available(macOS 10.15, *)
final class WalletTonConnectLoomSession {
    let context: any AccountContextProtocol
    let environment: WalletUIEnvironment
    let walletContext: WalletContext
    let subject: WalletTonConnectSubject
    let isSigning: Bool
    let images: LoomImagePipeline
    private(set) var card: WalletHomeLoomMedia!
    private weak var modal: LoomModalController?

    private let showConnectionSuccess: Bool
    private let requestingBot: Peer?
    private let inputDelay: TimeInterval
    private let approveRequest: (@escaping (Result<Void, WalletContext.WalletError>) -> Void) -> Void
    private let cancelled: () -> Void
    private let closed: () -> Void
    private let completion = WalletTonConnectCompletion()
    private var inputGate = WalletTonConnectInputGate()
    private let inputGateOwner = NSObject()
    private let disposables = DisposableSet()

    private var walletState: WalletContext.State
    private var accountName = ""
    private var iconData: WalletDecodedAppIcon?
    private var iconVersion = 0
    private lazy var headerImage = makeHeaderImage()
    private weak var preview: LoomScreenController?
    private weak var transferCardControl: WalletTransferCardLoomControl?
    private var processing = false
    private var listeners: [Int: (Value) -> Void] = [:]
    private var nextListener = 0
    private var started = false
    private var didAttachModal = false

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, subject: WalletTonConnectSubject, showConnectionSuccess: Bool, requestingBot: Peer?, inputDelay: TimeInterval, approve: @escaping (@escaping (Result<Void, WalletContext.WalletError>) -> Void) -> Void, cancelled: @escaping () -> Void, closed: @escaping () -> Void) {
        self.context = context
        self.environment = environment
        self.walletContext = walletContext
        self.subject = subject
        self.showConnectionSuccess = showConnectionSuccess
        self.requestingBot = requestingBot
        self.inputDelay = inputDelay
        self.approveRequest = approve
        self.cancelled = cancelled
        self.closed = closed
        self.walletState = walletContext.stateValue
        switch subject {
        case .connection: self.isSigning = false
        case let .operation(request): self.isSigning = WalletTransferPresentation(request: request, walletState: nil).isSigning
        }
        self.images = LoomImagePipeline()
        self.card = WalletHomeLoomMedia(context: context, environment: environment, stage: WalletCollectablesStage(context: context, environment: environment, walletContext: walletContext), receive: { [weak self] source in
            guard let self, let address = self.walletState.walletAddress, !address.isEmpty else { return }
            if let controller = WalletReceiveController(context: self.context, environment: self.environment, walletContext: self.walletContext, address: address) {
                showModal(with: controller, for: self.context.window, morphSource: source)
            }
        }, openCollectible: { _ in }, cardDidLayout: { _ in })
        WalletHomeLoomSession.registerImages(images)
        images.register("walletTC:appIcon:") { [weak self] _, _, _, deliver in
            guard let self else {
                deliver(nil, true)
                return nil
            }
            deliver(self.iconData?.image ?? walletFallbackAppIcon(self.subject.applicationName), true)
            return nil
        }
        images.register("walletTC:signingWarning") { _, _, _, deliver in
            deliver(theme.icons.errorImage, true)
            return nil
        }
        images.register("walletTC:preview:") { name, _, _, deliver in
            let kind: WalletTransferPreviewIconKind
            switch name.dropFirst("walletTC:preview:".count) {
            case "incoming": kind = .incoming
            case "outgoing": kind = .outgoing
            case "contract": kind = .contract
            default: kind = .transfer
            }
            deliver(walletTransferPreviewIcon(kind), true)
            return nil
        }
    }

    deinit {
        guard didAttachModal else { return }
        context.window.removeAllHandlers(for: inputGateOwner)
        disposables.dispose()
        closed()
    }

    func attach(to modal: LoomModalController) {
        self.modal = modal
        didAttachModal = true
    }

    var media: LoomNativeControlFactory {
        let cardMedia = card.media
        return { [weak self] element, theme in
            if element.style.image == "wallet.transferCard" {
                guard let self else { return nil }
                let control = WalletTransferCardLoomControl(session: self)
                self.transferCardControl = control
                return control
            }
            return cardMedia(element, theme)
        }
    }

    var measure: LoomNativeControlMeasure {
        let cardMeasure = card.measure
        return { element, width in
            if element.style.image == "wallet.transferCard" {
                let cardWidth = min(walletTransferCardReferenceSize.width, width)
                return NSMakeSize(width, ceil(cardWidth * walletTransferCardReferenceSize.height / walletTransferCardReferenceSize.width))
            }
            return cardMeasure(element, width)
        }
    }

    private func startIfNeeded() {
        guard !started else { return }
        started = true
        inputGate.appear(now: ProcessInfo.processInfo.systemUptime, delay: inputDelay)
        if inputDelay > 0 {
            for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp] {
                context.window.set(mouseHandler: { [weak self] _ in
                    guard let self else { return .invokeNext }
                    return self.inputGate.allowsInput(now: ProcessInfo.processInfo.systemUptime) ? .invokeNext : .invoked
                }, with: inputGateOwner, for: type, priority: .supreme)
            }
        }
        disposables.add((walletContext.state |> deliverOnMainQueue).start(next: { [weak self] state in
            self?.walletState = state
            self?.publish()
        }))
        let environment = self.environment
        disposables.add((walletUIPeerView(peerId: context.peerId, postbox: context.account.postbox) |> deliverOnMainQueue).start(next: { [weak self] peer in
            self?.accountName = peer.map { environment.peerTitle($0, compact: false).uppercased() } ?? ""
            self?.publish()
        }))
        let iconSignal: Signal<WalletDecodedAppIcon?, NoError>
        if let requestingBot {
            iconSignal = environment.ownerAvatar(requestingBot, size: NSMakeSize(88, 88), font: .medium(40)) |> map { image in
                guard let image, let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return nil }
                return WalletDecodedAppIcon(data: data, image: image)
            }
        } else {
            iconSignal = walletFetchAppIcon(context: context, icon: subject.icon)
        }
        disposables.add((iconSignal |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self, let data else { return }
            self.iconData = data
            self.iconVersion += 1
            self.headerImage = self.makeHeaderImage()
            self.preview?.rightModalHeader = self.headerIcon
            self.modal?.modal?.updateHeader(animated: false)
            self.publish()
        }))
    }

    func didAppear() {
        inputGate.appear(now: ProcessInfo.processInfo.systemUptime, delay: inputDelay)
        publish()
        publishWhenInputOpens()
    }

    private func publishWhenInputOpens() {
        let remaining = inputGate.acceptsInputAfter - ProcessInfo.processInfo.systemUptime
        guard remaining > 0 else { return }
        Queue.mainQueue().after(remaining) { [weak self] in
            guard let self else { return }
            self.publish()
            self.publishWhenInputOpens()
        }
    }

    private var inputOpen: Bool {
        return inputGate.allowsInput(now: ProcessInfo.processInfo.systemUptime)
    }

    private func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
        startIfNeeded()
        let id = nextListener
        nextListener += 1
        listeners[id] = update
        update(record())
        return { [weak self] in self?.listeners[id] = nil }
    }

    private func publish() {
        let value = record()
        for listener in listeners.values { listener(value) }
        var address = ""
        if case let .wallet(info) = walletState.phase {
            address = info.address
        }
        card.update(card: WalletHomeLoomMedia.Card(balance: walletState.balance.currentValue ?? 0, fiatText: walletFiatText(walletState), name: accountName, address: address))
        transferCardControl?.apply()
    }

    var acceptTitle: String {
        switch subject {
        case .connection: return "Wallet.Controller.Connect"
        case .operation: return isSigning ? "Wallet.Controller.Sign" : "Wallet.Controller.Confirm"
        }
    }

    var headerTitle: String {
        guard showsRootHeaderIcon else { return "" }
        if let requestingBot {
            return environment.peerTitle(requestingBot, compact: false)
        }
        return isSigning ? L.wallet.controllerSignData : L.wallet.controllerConfirmAction
    }

    var headerSubtitle: String {
        return showsRootHeaderIcon ? subject.domain : ""
    }

    var showsRootHeaderIcon: Bool {
        isSigning || requestingBot != nil
    }

    private func makeHeaderImage() -> CGImage? {
        walletAppIconImage(data: iconData, applicationName: subject.applicationName, size: 36, cornerRadius: 18)
    }

    var headerIcon: ModalHeaderData {
        ModalHeaderData(image: headerImage, isCloseButton: false)
    }

    func openPreview() {
        guard let modal, preview == nil, case .operation = subject,
              let page = LoomScreens.page("wallet.tonconnect.preview", from: modal.screen, state: [:]) else { return }
        page.centerModalHeader = ModalHeaderData(title: L.wallet.controllerConfirmAction, subtitle: subject.domain)
        page.rightModalHeader = headerIcon
        preview = page
        modal.push(page, animated: true)
    }

    var analytics: String {
        switch subject {
        case .connection: return "wallet.ton_connect.connect"
        case .operation: return isSigning ? "wallet.ton_connect.sign_data" : "wallet.ton_connect.operation"
        }
    }

    func record() -> Value {
        var fields: [String: Value] = [
            "ready": .bool(true),
            "button": .record(["title": .string(acceptTitle)]),
            "inputLocked": .bool(!inputOpen),
            "processing": .bool(processing),
            "appIcon": .string("walletTC:appIcon:\(iconVersion)"),
            "domain": .string(subject.domain),
        ]
        switch subject {
        case let .connection(request):
            var permissions: [String] = [L.wallet.controllerPermissionViewWallet]
            for permission in request.permissions {
                if case let .proof(domain) = permission {
                    permissions.append(L.wallet.controllerPermissionProof(domain))
                }
            }
            fields["mode"] = .string("connection")
            fields["appTitle"] = .string(L.wallet.controllerConnectTo(subject.applicationName))
            fields["permission"] = .string(permissions.joined(separator: "\n\n"))
            fields["notice"] = .string(L.wallet.controllerNoFundsWithoutPermission(request.applicationName))
        case let .operation(request):
            let presentation = WalletTransferPresentation(request: request, walletState: walletState)
            if let signing = presentation.signingContent {
                fields["mode"] = .string("signing")
                fields["signing"] = WalletTonConnectLoomSession.signingRecord(signing)
                fields["footer"] = .string([signing.explanation, presentation.submissionText, presentation.feeText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n"))
            } else {
                fields["mode"] = .string("operation")
                fields["appTitle"] = .string(L.wallet.controllerConfirmAction)
                fields["fee"] = .string(presentation.feeText)
            }
            fields["preview"] = WalletTonConnectLoomSession.previewRecord(request: request, presentation: presentation)
        }
        return .record(fields)
    }

    var transferCard: (amount: Int64, amountText: String?, fiatText: String?, recipientText: String)? {
        guard case let .operation(request) = subject else { return nil }
        let presentation = WalletTransferPresentation(request: request, walletState: walletState)
        let amountNanograms = presentation.amountNanograms
        let amount = amountNanograms.flatMap { Int64($0) }
        let amountText = amount == nil ? formatTonConnectNanograms(amountNanograms ?? "") : nil
        var fiatText: String?
        if let amount, let rate = walletState.fiat.selectedRate {
            fiatText = formatTonFiatValue(amount, rate: rate.unitsPerGram, currencySymbol: walletState.fiat.selectedCurrency.symbol, maxDecimalPositions: amount == 0 ? 0 : 2)
        }
        return (amount ?? 0, amountText, fiatText, presentation.recipientTitle ?? walletTransferCardRecipientText(presentation.recipient))
    }

    static func signingRecord(_ content: WalletTransferPresentation.SigningContent) -> Value {
        func fields(_ groups: [[WalletTransferPresentation.SigningField]]) -> Value {
            var text = ""
            var position = 0
            var runs: [LoomRun] = []
            for (groupIndex, group) in groups.enumerated() {
                if groupIndex > 0 {
                    text += "\n\n"
                    position += 2
                }
                for (index, field) in group.enumerated() {
                    if index > 0 {
                        text += "\n"
                        position += 1
                    }
                    let indent = String(repeating: "  ", count: max(0, min(field.depth, 4)))
                    let label = indent + field.name + ": "
                    let length = label.utf16.count
                    var run = LoomRun(location: position, length: length)
                    run.color = .token("secondary")
                    runs.append(run)
                    text += label + field.value
                    position += length + field.value.utf16.count
                }
            }
            let spans = LoomParsedSpans(LoomRichText(string: text, runs: runs))
            return .record(["kind": .string("fields"), "spans": .spans(spans)])
        }
        switch content {
        case let .text(value):
            return .record(["kind": .string("text"), "text": .string(value)])
        case let .cell(list):
            return fields([list])
        case let .message(groups):
            return fields(groups)
        case .binary:
            return .record(["kind": .string("binary")])
        }
    }

    static func previewRecord(request: WalletContext.TonConnectOperationRequest, presentation: WalletTransferPresentation) -> Value {
        let messages: [Value] = request.messages.enumerated().map { index, message in
            let destination = WalletContext.transferAddress(from: message.destination) ?? message.destination
            return .record([
                "id": .string("message_\(index)"),
                "title": .string(formatTonConnectGrams(message.amountNanograms)),
                "subtitle": .string(L.wallet.controllerToAddress(walletTransferShortAddress(destination))),
            ])
        }
        let items: [Value] = presentation.previewItems.map { item in
            let content = walletTransferPreviewRowContent(item, fallbackDestination: request.messages.first?.destination)
            var amount = ""
            var amountColor = "text"
            if let value = item.amount, let direction = item.direction {
                amount = (direction == .incoming ? "+" : "−") + formatTonConnectNanograms(value)
                amountColor = direction == .incoming ? "green" : "text"
            }
            let comment = item.comment?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let icon: String
            switch content.icon {
            case .incoming: icon = "walletTC:preview:incoming"
            case .outgoing: icon = "walletTC:preview:outgoing"
            case .contract: icon = "walletTC:preview:contract"
            case .transfer: icon = "walletTC:preview:transfer"
            }
            return .record([
                "id": .string("preview_" + item.id),
                "icon": .string(icon),
                "title": .string(content.title),
                "subtitle": .string(content.subtitle ?? ""),
                "failed": .bool(!item.succeeded),
                "amount": .string(amount),
                "amountColor": .string(amountColor),
                "comment": .string(comment),
            ])
        }
        return .record([
            "transfersTitle": .string(request.messages.count == 1 ? L.wallet.controllerTransferHeader : L.wallet.controllerTransfersHeader),
            "messages": .list(messages),
            "items": .list(items),
            "footer": .string([presentation.submissionText, presentation.feeText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")),
        ])
    }

    func approve() {
        guard inputOpen else { return }
        let requiresAuthorization: Bool
        switch subject {
        case .connection: requiresAuthorization = false
        case .operation: requiresAuthorization = true
        }
        let subject = self.subject
        let showConnectionSuccess = self.showConnectionSuccess
        let environment = self.environment
        let window = context.window
        walletBeginTonConnectApproval(isProcessing: processing, requiresAuthorization: requiresAuthorization, setProcessing: { [weak self] value in
            self?.processing = value
            self?.publish()
        }, approve: approveRequest, finish: completion.finish, close: { [weak self] in
            self?.modal?.closeDirectly()
        }, connectionSucceeded: {
            if showConnectionSuccess, case let .connection(request) = subject {
                Queue.mainQueue().after(0.25) {
                    environment.showModalText(for: window, text: L.wallet.controllerConnectedTo(request.applicationName), title: L.wallet.controllerConnectionSuccessful)
                }
            }
        }, failure: {
            let errorText: String
            switch subject {
            case .connection: errorText = L.wallet.controllerConnectFailed
            case .operation: errorText = L.wallet.controllerRequestFailed
            }
            environment.alert(for: window, info: errorText)
        })
    }

    func reject() {
        let cancelled = self.cancelled
        completion.rejectAndClose(cancelled: cancelled, close: { [weak self] in
            self?.modal?.closeDirectly()
        })
    }

    func dismiss() {
        completion.dismiss { [weak self] in
            self?.modal?.closeDirectly()
        }
    }

    static func make(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, subject: WalletTonConnectSubject, showConnectionSuccess: Bool, requestingBot: Peer?, inputDelay: TimeInterval, approve: @escaping (@escaping (Result<Void, WalletContext.WalletError>) -> Void) -> Void, cancelled: @escaping () -> Void, closed: @escaping () -> Void) -> (session: WalletTonConnectLoomSession, libraries: LoomLibraries) {
        let session = WalletTonConnectLoomSession(context: context, environment: environment, walletContext: walletContext, subject: subject, showConnectionSuccess: showConnectionSuccess, requestingBot: requestingBot, inputDelay: inputDelay, approve: approve, cancelled: cancelled, closed: closed)
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementSource("walletTonConnect.state") { [weak session] _, _, update in
            session?.subscribe(update) ?? {}
        }
        libraries.implementAction("walletTonConnect.approve") { [weak session] _, _ in
            session?.approve()
        }
        libraries.implementAction("walletTonConnect.reject") { [weak session] _, _ in
            session?.reject()
        }
        return (session, libraries)
    }
}

@available(macOS 10.15, *)
private final class WalletTransferCardLoomControl: LoomNativeControl {
    private let host = WalletTransferCardLoomHost(frame: .zero)
    private weak var session: WalletTonConnectLoomSession?

    init(session: WalletTonConnectLoomSession?) {
        self.session = session
        host.card.transferInfoAction = { [weak session] in
            session?.openPreview()
        }
        host.openPreview = { [weak session] in session?.openPreview() }
        apply()
    }

    var view: NSView { host }

    fileprivate func apply() {
        guard let transfer = session?.transferCard else { return }
        host.card.updateTransfer(amount: transfer.amount, amountText: transfer.amountText, fiatText: transfer.fiatText, recipientText: transfer.recipientText)
        host.amount = transfer.amountText ?? walletTonAccessibilityText(formatTonAmountText(transfer.amount, maxDecimalPositions: 9))
        host.details = [transfer.fiatText, transfer.recipientText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        apply()
    }
}

@available(macOS 10.15, *)
private final class WalletTransferCardLoomHost: NSView {
    let card = WalletCardView(frame: .zero)
    var amount = ""
    var details = ""
    var openPreview: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.zPosition = 10
        addSubview(card)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let width = min(walletTransferCardReferenceSize.width, bounds.width)
        let height = ceil(width * walletTransferCardReferenceSize.height / walletTransferCardReferenceSize.width)
        let x = floorToScreenPixels(window?.backingScaleFactor ?? 2, (bounds.width - width) / 2)
        let frame = CGRect(x: x, y: 0, width: width, height: height)
        if card.frame != frame { card.frame = frame }
        card.layoutSubtreeIfNeeded()
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityChildren() -> [Any]? { nil }
    override func accessibilityLabel() -> String? { amount }
    override func accessibilityValue() -> Any? { details.isEmpty ? nil : details }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        [NSAccessibilityCustomAction(name: L.voiceOver.commonInfo, handler: { [weak self] in
            guard let action = self?.openPreview else { return false }
            action()
            return true
        })]
    }
}
