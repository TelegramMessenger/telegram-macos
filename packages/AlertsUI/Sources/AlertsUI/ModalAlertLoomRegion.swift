import AppKit
import InputDataUI
import LoomCore
import LoomUI

public extension ModalAlertData {
    struct LoomRegion {
        public var source: LoomScreenSource
        public var state: [String: Value]
        public var height: (CGFloat) -> CGFloat
        public var account: AnyObject?
        public var libraries: LoomLibraries?
        public var images: LoomImageSource?
        public var media: LoomNativeControlFactory?
        public var mediaMeasure: LoomNativeControlMeasure?
        public var layers: LoomHostedLayerFactory?
        public var hostText: LoomHostText?
        public var onEvent: ((String, [Value]) -> Void)?

        public init(
            source: LoomScreenSource,
            state: [String: Value] = [:],
            height: @escaping (CGFloat) -> CGFloat,
            account: AnyObject? = nil,
            libraries: LoomLibraries? = nil,
            images: LoomImageSource? = nil,
            media: LoomNativeControlFactory? = nil,
            mediaMeasure: LoomNativeControlMeasure? = nil,
            layers: LoomHostedLayerFactory? = nil,
            hostText: LoomHostText? = nil,
            onEvent: ((String, [Value]) -> Void)? = nil
        ) {
            self.source = source
            self.state = state
            self.height = height
            self.account = account
            self.libraries = libraries
            self.images = images
            self.media = media
            self.mediaMeasure = mediaMeasure
            self.layers = layers
            self.hostText = hostText
            self.onEvent = onEvent
        }

        public init(
            source: LoomScreenSource,
            state: [String: Value] = [:],
            height: CGFloat,
            account: AnyObject? = nil,
            libraries: LoomLibraries? = nil,
            images: LoomImageSource? = nil,
            media: LoomNativeControlFactory? = nil,
            mediaMeasure: LoomNativeControlMeasure? = nil,
            layers: LoomHostedLayerFactory? = nil,
            hostText: LoomHostText? = nil,
            onEvent: ((String, [Value]) -> Void)? = nil
        ) {
            self.init(source: source, state: state, height: { _ in height }, account: account, libraries: libraries,
                      images: images, media: media, mediaMeasure: mediaMeasure, layers: layers, hostText: hostText, onEvent: onEvent)
        }
    }
}

private final class ModalAlertLoomRegionView: NSView {
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        for view in subviews where view.frame != bounds {
            view.frame = bounds
        }
    }
}

final class ModalAlertLoomRegionControl: LoomNativeControl {
    private let container = ModalAlertLoomRegionView(frame: .zero)
    private let session: ModalAlertLoomLibrary.Session
    private let slot: ModalAlertLoomLibrary.Slot
    private var screen: LoomEmbeddedScreen?
    private var appliedState: [String: Value] = [:]
    private var appliedSize: CGSize = .zero

    var view: NSView { container }

    init(session: ModalAlertLoomLibrary.Session, slot: ModalAlertLoomLibrary.Slot) {
        self.session = session
        self.slot = slot
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let size = element.frame.size
        guard size.width > 0, size.height > 0, let region = session.region(for: slot) else { return }
        var needsRender = false
        if screen == nil {
            guard let created = makeScreen(region, size: size) else { return }
            screen = created
            appliedState = region.state
            appliedSize = size
            container.addSubview(created.view)
            needsRender = true
        }
        guard let screen else { return }
        if size != appliedSize {
            appliedSize = size
            if let widthState = screen.document.meta["widthState"]?.asString {
                screen.view.runtime.set(widthState, .int(Int(size.width)))
            }
            if let heightState = screen.document.meta["heightState"]?.asString {
                screen.view.runtime.set(heightState, .int(Int(size.height)))
            }
            needsRender = true
        }
        screen.view.frame = CGRect(origin: .zero, size: size)
        if needsRender {
            screen.view.updateNow()
        }
    }

    func apply(_ region: ModalAlertData.LoomRegion) {
        guard let screen else { return }
        for name in appliedState.keys where region.state[name] == nil {
            screen.view.runtime.set(name, .null)
        }
        for (name, value) in region.state where appliedState[name] != value {
            screen.view.runtime.set(name, value)
        }
        appliedState = region.state
        screen.onEvent = region.onEvent
        screen.view.updateNow()
    }

    private func makeScreen(_ region: ModalAlertData.LoomRegion, size: CGSize) -> LoomEmbeddedScreen? {
        guard let environment = InputDataUIHooks.shared.loomEnvironment(session.currentPresentation),
              let screen = LoomEmbeddedScreen(
                region.source, environment: environment, account: region.account, frame: CGRect(origin: .zero, size: size),
                state: region.state, libraries: region.libraries, images: region.images, media: region.media,
                mediaMeasure: region.mediaMeasure, layers: region.layers,
                automaticallyUpdatesAppearance: session.fixedPresentation == nil, rendersInitially: false,
                hostTextRegistry: region.hostText
              ) else { return nil }
        if let fixed = session.fixedPresentation {
            screen.presentationOverride = fixed
        }
        screen.view.backgroundToken = "clear"
        screen.view.acceptsFocus = false
        screen.view.shapesOffMain = false
        screen.onEvent = region.onEvent
        return screen
    }
}
