import Foundation
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import TelegramContext
import TelegramUtils

public final class LoomPeerStatusBadge {
    private static let document: Document? = {
        guard let url = Bundle.module.url(forResource: "peer.status.badge", withExtension: "loomb", subdirectory: "Loom"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? Document(data: data, limits: .bundled)
    }()

    public let view: LoomView
    let status = PremiumStatusLayer()
    private var published: (size: CGSize, label: String)?
    var onSize: ((CGSize) -> Void)?

    public convenience init?(context: LoomUIContext) {
        self.init(theme: context.theme, localize: context.localize)
    }

    init?(theme: LoomTheme, localize: @escaping (String) -> String) {
        guard let document = Self.document else { return nil }
        view = LoomView(document: document, context: LoomUIContext(theme: theme, localize: localize), frame: .zero, trust: .app, startsSources: false, rendersInitially: false)
        view.hostedLayers = { [weak self] _ in self?.status }
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.hitTestRegions = []
        #if canImport(AppKit) && !LOOM_PORTABLE
        view.pointerTrackingRects = []
        #endif
        status.visibilityView = view as? PlatformHost
        status.onUpdate = { [weak self] in self?.publish() }
    }

    public func set(_ peer: Peer, left: Bool, selected: Bool, context: any AccountContextProtocol) {
        guard published == nil, PremiumStatusControl.hasControl(peer, left: left) else { return }
        status.set(peer, account: context.account, inlinePacksContext: context.inlinePacksContext, left: left, color: nil, isSelected: selected,
                   isBig: false, animated: false, playTwice: false, isLite: TelegramUtilsHooks.shared.isLite(.emoji), autoupdate: true)
    }

    private func publish() {
        guard let presentation = status.presentation, presentation.shown else { return }
        let size = status.size
        let label = presentation.label.rawValue
        if published?.size != size || published?.label != label {
            published = (size, label)
            view.publish("badge", .record(LoomRecord(["width": .double(Double(size.width)), "height": .double(Double(size.height)),
                                                      "label": .string(label)])))
            view.updateNow()
        }
        onSize?(size)
    }
}

extension PremiumStatusLayer: LoomLayerProvider {
    public var nativeContent: LoomHostLayer { layer as SimpleLayer }
    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {}
}
