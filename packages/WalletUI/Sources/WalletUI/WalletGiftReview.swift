import Cocoa
import ColorPalette
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import TelegramContext
import TelegramTheme
import TGUIKit

public struct WalletGiftReviewRow {
    public struct Badge {
        public let title: String
        public let color: NSColor?

        public init(title: String, color: NSColor?) {
            self.title = title
            self.color = color
        }
    }

    public let label: String
    public let value: String
    public let detail: String?
    public let gram: Bool
    public let isAddress: Bool
    public let spokenValue: String?
    public let badge: Badge?

    public init(label: String, value: String, detail: String? = nil, gram: Bool = false, isAddress: Bool = false, spokenValue: String? = nil, badge: Badge? = nil) {
        self.label = label
        self.value = value
        self.detail = detail
        self.gram = gram
        self.isAddress = isAddress
        self.spokenValue = spokenValue
        self.badge = badge
    }
}

public struct WalletGiftReviewHeaderRegion {
    public var state: [String: Value]
    public var images: LoomImageSource?
    public var layers: LoomHostedLayerFactory?
    public var onEvent: ((String, [Value]) -> Void)?

    public init(state: [String: Value], images: LoomImageSource?, layers: LoomHostedLayerFactory?, onEvent: ((String, [Value]) -> Void)?) {
        self.state = state
        self.images = images
        self.layers = layers
        self.onEvent = onEvent
    }
}

public struct WalletGiftReview {
    public typealias Header = (_ close: (() -> Void)?) -> WalletGiftReviewHeaderRegion

    public let title: String
    public let summary: String
    public let confirmationTitle: String
    public let rows: [WalletGiftReviewRow]
    public let note: NSAttributedString?
    public let showsCloseButton: Bool
    public let header: Header?

    public init(title: String, summary: String, confirmationTitle: String, rows: [WalletGiftReviewRow], note: NSAttributedString?, showsCloseButton: Bool, header: Header?) {
        self.title = title
        self.summary = summary
        self.confirmationTitle = confirmationTitle
        self.rows = rows
        self.note = note
        self.showsCloseButton = showsCloseButton
        self.header = header
    }
}

func walletGiftReviewApplyHeader(_ region: WalletGiftReviewHeaderRegion?, to state: inout [String: Value]) {
    state["giftHeader"] = region?.state["header"]
}

@available(macOS 10.15, *)
public func walletGiftReviewController(context: any AccountContextProtocol, review: WalletGiftReview, approved: @escaping () -> Void, dismissed: @escaping () -> Void) -> ModalViewController? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let compact = review.header == nil
    let width: CGFloat = compact ? 300 : 320
    let session = WalletGiftReviewSession()
    let region = review.header?(review.showsCloseButton ? { [weak session] in session?.modal?.close() } : nil)
    let monochrome = theme.colors.parent.isMonochrome
    var state = walletGiftReviewState(review, compact: compact, width: width)
    walletGiftReviewApplyHeader(region, to: &state)
    var meta: [String: Value] = [
        "width": .double(Double(width)),
        "modalBackground": .string(monochrome ? (theme.colors.isDark ? "surface" : "card") : "background"),
        "border": .bool(monochrome),
    ]
    if compact {
        meta["header"] = .bool(true)
        meta["headerContentInset"] = .int(56)
        meta["closeButton"] = .bool(review.showsCloseButton)
    }
    guard let modal = LoomScreens.make(.bundled(id: "wallet.giftReview", bundle: .module), environment: walletGiftReviewLoomEnvironment(base), account: context,
                                       title: compact ? review.title : nil,
                                       buttonTitle: compact ? nil : review.confirmationTitle,
                                       state: state,
                                       libraries: LoomLibraries(LoomTelegramLibraries.declarations),
                                       layers: region?.layers,
                                       images: region?.images,
                                       modal: { WalletLoomModalController($0, modalInteractions: $1, size: $2) },
                                       meta: meta,
                                       onResult: {
                                           guard $0.isTruthy, !session.confirmed else { return }
                                           session.confirmed = true
                                           approved()
                                       },
                                       onClose: {
                                           if !session.confirmed { dismissed() }
                                       }) as? LoomModalController else { return nil }
    session.modal = modal
    if let onEvent = region?.onEvent {
        modal.screen.onEvent = onEvent
    }
    return modal
}
