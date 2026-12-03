import AppKit
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme
import TGUIKit

public func StoryCreationController(context: any AccountContextProtocol, availableSize: NSSize? = nil) -> ModalViewController? {
    let presentation = TelegramThemeHooks.shared.darkAppearance()
    guard let environment = InputDataUIHooks.shared.loomEnvironment(presentation) else { return nil }
    let size = availableSize.map { StoryCreationView.preferredSize(in: $0) } ?? CGSize(width: 420, height: 700)
    let bundle = StoryCreationLoomLibrary.make(context: context, initialSize: size)
    return LoomScreens.make(
        .bundled(id: "stories.creation", bundle: .module),
        environment: environment,
        account: context,
        state: ["viewWidth": .double(Double(size.width)), "viewHeight": .double(Double(size.height))],
        libraries: bundle.libraries,
        media: bundle.media,
        layers: bundle.layers,
        images: bundle.images,
        modal: { StoryCreationModalController($0, modalInteractions: $1, size: $2, resizeViewport: bundle.resizeViewport) },
        meta: ["width": .double(Double(size.width)), "height": .double(Double(size.height))]
    ) as? ModalViewController
}

private final class StoryCreationModalController: LoomModalController {
    private let resizeViewport: (CGSize) -> Void

    init(_ screen: LoomScreenController, modalInteractions: ModalInteractions?, size: NSSize, resizeViewport: @escaping (CGSize) -> Void) {
        self.resizeViewport = resizeViewport
        super.init(screen, modalInteractions: modalInteractions, size: size)
    }

    override var dynamicSize: Bool { true }

    override func measure(size: NSSize) {
        modal?.resize(with: StoryCreationView.preferredSize(in: size), animated: false)
    }

    override func didResizeView(_ size: NSSize, animated: Bool) {
        super.didResizeView(size, animated: animated)
        resizeViewport(size)
    }

    override func modalBackgroundClick() {
        if !screen.handle("backdropClick") {
            super.modalBackgroundClick()
        }
    }
}
