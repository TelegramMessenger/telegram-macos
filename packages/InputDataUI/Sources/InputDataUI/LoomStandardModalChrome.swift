import Cocoa
import LoomCore
import LoomUI
import TGUIKit

enum LoomStandardModalChrome {
    private final class HeaderHitRegion: NSView {
        override var isFlipped: Bool { true }
        override var wantsDefaultClipping: Bool { false }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard frame.contains(point) else { return nil }
            return super.hitTest(point)
        }
    }

    private static let headerShadowOverflow: CGFloat = 30

    private static func chromeContext(_ base: LoomUIContext) -> LoomUIContext {
        var context = base
        context.theme.nativeFonts["modalWindowTitle"] = NSFont.medium(.title)
        context.theme.nativeFonts["modalPrimaryAction"] = NSFont.medium(.text)
        return context
    }

    static func make(
        on surface: LoomModalView,
        chrome: ModalStandardChrome,
        headerDocument: Document?,
        footerDocument: Document,
        title: String,
        acceptTitle: String,
        context: LoomUIContext,
        update: @escaping () -> (context: LoomUIContext, title: String, acceptTitle: String)?
    ) -> ModalPresentationSurface {
        let context = chromeContext(context)
        let header = headerDocument.map {
            LoomView(document: $0, context: context, initialState: ["title": .string(title)], trust: .app)
        }
        let footer = LoomView(document: footerDocument, context: context, initialState: ["title": .string(acceptTitle)], trust: .app)
        for view in [header, footer].compactMap({ $0 }) {
            view.backgroundToken = "clear"
            view.acceptsFocus = false
            view.usesWindowPointerForPressTarget = { $0.kind == .button }
        }
        header?.onEmit = { event, _ in
            if event == "close" { chrome.close() }
        }
        footer.onEmit = { event, _ in
            if event == "done" { chrome.accept() }
        }
        let headerHitRegion = header.map { header in
            let region = HeaderHitRegion()
            if #available(macOS 14.0, *) { region.clipsToBounds = false }
            region.addSubview(header)
            return region
        }

        surface.mountControllerChrome(header: headerHitRegion, footer: footer)
        surface.onParentResize = chrome.parentResized

        func layout(_ size: NSSize, animated: Bool) {
            headerHitRegion?.frame = NSRect(x: 0, y: 0, width: size.width, height: chrome.headerHeight)
            header?.frame = NSRect(x: 0, y: 0, width: size.width, height: chrome.headerHeight + headerShadowOverflow)
            let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate
            transition.updateFrame(view: footer, frame: NSRect(x: 0, y: size.height - chrome.footerHeight, width: size.width, height: chrome.footerHeight))
        }
        layout(chrome.size, animated: false)

        return ModalPresentationSurface(
            rootView: surface,
            containerView: surface.containerView,
            clippedContainerView: surface.clippedContainerView,
            resize: { size, animated in
                surface.resizeControllerSurface(size, animated: animated)
                layout(size, animated: animated)
            },
            updateChrome: {
                guard let state = update() else { return }
                let context = chromeContext(state.context)
                header?.update(context: context)
                footer.update(context: context)
                header?.runtime.set("title", .string(state.title))
                footer.runtime.set("title", .string(state.acceptTitle))
            }
        )
    }
}
