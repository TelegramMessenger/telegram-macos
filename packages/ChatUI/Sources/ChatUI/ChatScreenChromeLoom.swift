import Foundation
import LoomAppKit
import TelegramContext
import TelegramMedia
import TelegramTheme
import InputDataUI
import LoomCore; import PlatformServices
import LoomUI

final class ChatScreenChromeHost {
    typealias Motion = ChatInputRootGlassLoomHost.Motion

    private static let identifier = "chat.screen.chrome"

    static func isRecordingNavigationHit(in window: PlatformWindow, at point: NSPoint) -> Bool {
        var view = window.host(at: point)
        while let current = view {
            if let loom = current as? LoomView, loom.identifier?.rawValue == identifier {
                return containsNavigationHit(in: loom, at: loom.convert(point, from: nil))
            }
            view = current.parentHost
        }
        return false
    }

    static func containsNavigationHit(in view: LoomView, at point: CGPoint) -> Bool {
        view.interactiveElement(at: point)?.style.id.hasPrefix("nav.") == true
    }

    let screen: LoomEmbeddedScreen
    var view: LoomView { screen.view }
    var onTap: ((String) -> Void)?
    private let images = LoomMediaImages(fallback: nil)
    private var wake: PlatformObservation?

    init?(account: AnyObject?, environment: LoomUIEnvironment, frame: NSRect, chatTheme: TelegramPresentationTheme) {
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.screen.chrome", bundle: .module), environment: environment, account: account, frame: frame, images: images) else { return nil }
        self.screen = screen
        screen.presentationOverride = chatTheme
        view.identifier = .init(Self.identifier)
        view.nativeAppearanceSpringPivot = { [weak view] element, native in
            guard let view, element.style.image == "lottie:improving_video:tint", let panel = view.element(id: "video") else { return nil }
            let frame = view.rect(of: panel)
            return native.convert(NSPoint(x: frame.midX, y: frame.midY), from: view)
        }
        view.passesThroughNonInteractive = true
        view.bypassesLoomParentResponder = true
        view.pointerTrackingRects = []
        screen.onEvent = { [weak self] name, args in
            guard let self else { return }
            if name == "tap", let id = args.first?.asString {
                onTap?(id)
            } else if name == "pointerRegions", args.count == 2 {
                view.pointerTrackingRects = (args[0].asList ?? []).compactMap(ChatScreenLoomLayout.rect)
                view.hostedSubviewPressRegions = (args[1].asList ?? []).compactMap { value in
                    guard let fields = value.asList, let scale = fields.last?.asFiniteDouble, let rect = ChatScreenLoomLayout.rect(.list(Array(fields.dropLast()))) else { return nil }
                    return LoomHostedSubviewPressRegion(rect: rect, scale: scale)
                }
            }
        }
        wake = Platform.current.workspace.observe(.didWake) { [weak screen] in _ = screen?.handle("wake") }
    }

    deinit { wake?.cancel() }

    func send(_ name: String, _ arguments: [Value], motion: Motion? = nil) {
        withoutLayerActions(unless: motion?.isAnimated == true) {
            _ = screen.handle(name, arguments + (motion.map { [.double($0.isAnimated ? $0.duration : 0), .string($0.curve)] } ?? []))
        }
    }

    func setVideoThumbnail(_ item: LoomMediaImages.Item?) {
        if let item { images.update(["videoThumb": item]) } else { images.remove(["videoThumb"]) }
    }
}
