import Cocoa
import ColorPalette
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramTheme
import TGUIKit

enum NoticeChromeRecord {
    static func fields(colors: ColorPalette, forceDark: Bool) -> [String: Value] {
        [
            "isDark": .bool(colors.isDark),
            "forceDark": .bool(forceDark),
            "tint": .string(colors.background.loomSRGBHex),
            "rim": .string(colors.text.withAlphaComponent(0.12).loomSRGBHex),
            "shadowColor": .string(colors.text.loomSRGBHex),
            "hairline": .double(Double(System.pixel)),
        ]
    }
}

enum ProgressModalLoomLibrary {
    static let iconName = "progressModal:icon"

    struct Screen {
        let libraries: LoomLibraries
        let images: LoomImageSource?
        let onClose: () -> Void
    }

    final class IconSource: LoomImageSource {
        private let icon: CGImage

        init(icon: CGImage) {
            self.icon = icon
        }

        func handles(_ name: String) -> Bool {
            name == ProgressModalLoomLibrary.iconName
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (_ image: CGImage?, _ animated: Bool) -> Void) -> LoomImageRequest? {
            guard name == ProgressModalLoomLibrary.iconName else { return nil }
            update(icon, false)
            return nil
        }
    }

    final class Session {
        enum Kind {
            case progress(disposable: Disposable)
            case success(icon: CGImage)
            case text(text: String, title: String?, button: String?, forceDark: Bool, callback: ((String) -> Void)?)
        }

        let kind: Kind
        let hostText = LoomHostText(limit: 3, keepsTextForRegistration: true)
        var currentTheme: PresentationTheme
        let maxSize: NSSize
        var onUpdate: ((Value) -> Void)?
        private var textNoticeSize: NSSize?
        private var disposed = false
        private var closed = false

        var preferredPresentation: TelegramPresentationTheme {
            (currentTheme as? TelegramPresentationTheme) ?? theme
        }

        var icon: CGImage? {
            if case let .success(icon) = kind { return icon }
            return nil
        }

        init(kind: Kind, initialTheme: PresentationTheme = presentation, maxSize: NSSize = NSMakeSize(480, 480)) {
            self.kind = kind
            self.currentTheme = initialTheme
            self.maxSize = maxSize
        }

        deinit {
            finish(cancelProgress: true)
        }

        func cancelProgress() {
            guard !disposed else { return }
            disposed = true
            if case let .progress(disposable) = kind {
                disposable.dispose()
            }
        }

        func finish(cancelProgress shouldCancel: Bool = false) {
            guard !closed else { return }
            closed = true
            onUpdate = nil
            hostText.removeAll()
            if shouldCancel {
                cancelProgress()
            }
        }

        func refreshTheme(_ updated: PresentationTheme) {
            guard !closed else { return }
            currentTheme = updated
            onUpdate?(computeRecord().value)
        }

        func invoke(_ value: String) {
            if case let .text(_, _, _, _, callback) = kind {
                callback?(value)
            }
        }

        func currentSize() -> NSSize {
            computeRecord().size
        }

        func computeRecord() -> (value: Value, size: NSSize) {
            switch kind {
            case .progress:
                let size = NSMakeSize(80, 80)
                return (record(
                    mode: "progress",
                    colors: currentTheme.colors,
                    forceDark: false,
                    size: size,
                    radius: 20
                ), size)

            case let .success(icon):
                let size = NSMakeSize(80, 80)
                return (record(
                    mode: "success",
                    colors: currentTheme.colors,
                    forceDark: false,
                    size: size,
                    radius: 10,
                    icon: ProgressModalLoomLibrary.iconName,
                    iconSize: icon.backingSize,
                    textMaxWidth: 0
                ), size)

            case let .text(text, title, button, forceDark, callback):
                let colors = forceDark ? darkPalette : currentTheme.colors
                let textColor: NSColor = forceDark ? .white : colors.text
                let linkColor = colors.link
                let fonts = presentation.fonts

                let titleMaxWidth = max(1, min(380, maxSize.width - 120))
                let titleFont = forceDark ? fonts.bold(.title) : fonts.medium(.title)
                let titleText = title.map {
                    NSAttributedString.initialize(string: $0, color: textColor, font: titleFont)
                }
                let titleLayout = titleText.flatMap {
                    TextSystem.shapeAttributedText($0, maxWidth: titleMaxWidth, alignment: .natural, lineLimit: 1)
                }
                let titleSize = titleLayout?.size ?? .zero

                let attr = parseMarkdownIntoAttributedString(text, attributes: MarkdownAttributes(
                    body: MarkdownAttributeSet(font: fonts.normal(.text), textColor: textColor),
                    bold: MarkdownAttributeSet(font: fonts.bold(.text), textColor: textColor),
                    link: MarkdownAttributeSet(font: fonts.normal(.title), textColor: linkColor),
                    linkAttribute: { contents in
                        return (NSAttributedString.Key.link.rawValue, contents)
                    }
                )).mutableCopy() as! NSMutableAttributedString
                attr.detectBoldColorInString(with: fonts.medium(.title))

                let textMaxWidth = max(1, min(400, maxSize.width - 80))
                let textLayout = measureBody(attr, width: textMaxWidth)
                let textSize = textLayout?.size ?? .zero

                let buttonLayout = button.flatMap {
                    let attributed = NSAttributedString.initialize(string: $0, color: linkColor, font: fonts.medium(.text))
                    return TextSystem.shapeAttributedText(attributed, maxWidth: .greatestFiniteMagnitude, alignment: .center, lineLimit: 1)
                }
                let buttonWidth = buttonLayout.map { $0.size.width + 10 } ?? 0
                let buttonHeight = buttonLayout?.size.height ?? 0
                let size = textNoticeSize ?? NSSize(width: max(textSize.width, titleSize.width) + 20 + buttonWidth,
                                                    height: textSize.height + titleSize.height + (title == nil ? 20 : 25))
                textNoticeSize = size

                let radius = min(size.height / 2, 20)
                return (record(
                    mode: "text",
                    colors: colors,
                    forceDark: forceDark,
                    size: size,
                    radius: radius,
                    titleSpans: hostedSpans(titleLayout, id: "title"),
                    textSpans: hostedSpans(textLayout, id: "body"),
                    textOriginY: title == nil ? round((size.height - textSize.height) / 2) : 15 + titleSize.height,
                    buttonSpans: hostedSpans(buttonLayout, id: "button"),
                    buttonWidth: buttonWidth,
                    buttonHeight: buttonHeight,
                    hasCallback: callback != nil
                ), size)
            }
        }

        private func record(
            mode: String,
            colors: ColorPalette,
            forceDark: Bool,
            size: NSSize,
            radius: CGFloat,
            icon: String = "",
            iconSize: NSSize = .zero,
            titleSpans: Value = .list([]),
            textSpans: Value = .list([]),
            textMaxWidth: CGFloat = 400,
            textOriginY: CGFloat = 10,
            buttonSpans: Value = .list([]),
            buttonWidth: CGFloat = 0,
            buttonHeight: CGFloat = 0,
            hasCallback: Bool = false
        ) -> Value {
            var fields = NoticeChromeRecord.fields(colors: colors, forceDark: forceDark)
            fields.merge([
                "mode": .string(mode),
                "width": .double(Double(size.width)),
                "height": .double(Double(size.height)),
                "radius": .double(Double(radius)),
                "icon": .string(icon),
                "iconWidth": .double(Double(iconSize.width)),
                "iconHeight": .double(Double(iconSize.height)),
                "titleSpans": titleSpans,
                "textSpans": textSpans,
                "textMaxWidth": .double(Double(textMaxWidth)),
                "textOriginY": .double(Double(textOriginY)),
                "buttonSpans": buttonSpans,
                "buttonWidth": .double(Double(buttonWidth)),
                "buttonHeight": .double(Double(buttonHeight)),
                "hasCallback": .bool(hasCallback),
            ]) { current, _ in current }
            return .record(fields)
        }

        private func measureBody(_ text: NSAttributedString, width: CGFloat) -> LoomHostTextLayout? {
            guard let layout = TextSystem.shapeAttributedText(text, maxWidth: width, alignment: .natural) else { return nil }
            var targets: [(range: NSRange, target: String)] = []
            text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, range, _ in
                if let target = value as? String { targets.append((range, target)) }
            }
            guard !targets.isEmpty else { return layout }
            return LoomHostTextLayout(lines: layout.lines, origins: layout.origins, size: layout.size, lineHeight: layout.lineHeight,
                                      string: text, paletteIdentity: 0, supported: true, links: targets)
        }

        private func hostedSpans(_ layout: LoomHostTextLayout?, id: String) -> Value {
            guard let layout else {
                hostText.unregister(id)
                return .list([])
            }
            let generation = hostText.register(id, layout.withFixedColors())
            return .list([.record(["text": .string(layout.string as String), "host": .string(id), "gen": .int(Int(generation))])])
        }
    }

    static func make(session: Session) -> Screen {
        let libraries = LoomLibraries([LoomTelegramLibraries.progressModal])

        libraries.implementSource("progressModal.state") { [session] _, _, update in
            session.onUpdate = update
            update(session.computeRecord().value)
            var applied = appAppearance
            let disposable = (appearanceSignal |> deliverOnMainQueue).start(next: { [weak session] appearance in
                guard appearance != applied else { return }
                applied = appearance
                session?.refreshTheme(appearance.presentation)
            })
            return { [weak session] in
                disposable.dispose()
                session?.onUpdate = nil
            }
        }

        libraries.implementAction("progressModal.cancel") { _, _ in
            session.cancelProgress()
        }

        libraries.implementAction("progressModal.invoke") { args, _ in
            session.invoke(args.first?.asString ?? "")
        }

        let images: LoomImageSource? = session.icon.map { IconSource(icon: $0) }
        return Screen(libraries: libraries, images: images, onClose: {
            session.finish(cancelProgress: false)
        })
    }

    static func presentProgress(for window: Window, disposable: Disposable) -> (() -> Void)? {
        let session = Session(kind: .progress(disposable: disposable), initialTheme: presentation)
        return present(session: session, for: window, options: [.contentBelowBackground], cancellable: true)
    }

    static func presentSuccess(for window: Window, icon: CGImage, background: NSColor) -> (() -> Void)? {
        _ = background
        let session = Session(kind: .success(icon: icon), initialTheme: presentation)
        return present(session: session, for: window, options: [.contentBelowBackground, .redirectMouseAfterClosing], cancellable: false)
    }

    static func presentText(
        for window: Window,
        text: String,
        title: String?,
        button: String?,
        presentation initialTheme: PresentationTheme,
        forceDark: Bool,
        callback: ((String) -> Void)?
    ) -> (() -> Void)? {
        let target = modalWindowRedirect?(window) ?? window
        let maxSize = modalParentViewRedirect?(target)?.frame.size ?? target.frame.size
        let session = Session(
            kind: .text(text: text, title: title, button: button, forceDark: forceDark, callback: callback),
            initialTheme: initialTheme,
            maxSize: maxSize
        )
        return present(session: session, for: window, options: [.overlay, .contentBelowBackground, .redirectMouseAfterClosing], cancellable: false)
    }

    private static func present(
        session: Session,
        for window: Window,
        options: LoomModalView.Options,
        cancellable: Bool
    ) -> (() -> Void)? {
        AlertsLoomScreens.ensureRegistered()
        var closeModal: () -> Void = {}
        guard let environment = InputDataUIHooks.shared.loomEnvironment(session.preferredPresentation),
              let controller = LoomScreens.controller(
                  "alerts.progress_modal",
                  environment: environment,
                  native: ["session": session],
                  onResult: { _ in closeModal() }
              ) as? LoomScreenController else {
            return nil
        }
        let size = session.currentSize()
        if case .text = session.kind {
            let modal = NoticeModalController(controller, size: size, bordered: true)
            closeModal = { [weak modal] in modal?.close() }
            showModal(with: modal, for: window, isOverlay: true, animationType: .scaleCenter)
            return closeModal
        }
        controller.loadViewIfNeeded(NSRect(origin: .zero, size: size))
        controller.view.autoresizingMask = []
        (controller.view as? View)?.backgroundColor = .clear
        controller.view.layer?.masksToBounds = false
        controller.loomView?.layer?.masksToBounds = false

        let style = LoomModalView.Style(dim: nil, closable: true, shadow: false)
        guard let notice = LoomModalView.present(
            controller.view,
            size: size,
            for: window,
            style: style,
            appear: .scaleCenter,
            options: options
        ) else { return nil }

        closeModal = { [weak notice] in
            notice?.close()
        }

        if cancellable {
            notice.onEscape = { [weak controller] in
                _ = controller?.handle("cancel")
                return true
            }
            notice.onBackgroundClick = { [weak controller] in
                _ = controller?.handle("cancel")
            }
        }

        var held: LoomScreenController? = controller
        notice.onDisappear = {
            let current = held
            held = nil
            if cancellable {
                _ = current?.handle("cancel")
            }
            current?.didRemovedFromStack()
        }

        return { [weak controller, weak notice] in
            if let controller, controller.handle("dismiss") {
                return
            }
            notice?.close()
        }
    }
}
