import BasicAlerts
import Cocoa
import CoreText
import ExportArchive
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TGUIKit

enum EncryptedExportReadyLoomLibrary {
    static func make(context: (any AccountContextProtocol)?, box: ExportPasswordBox, folderURL: URL, window: Window?) -> (libraries: LoomLibraries, media: LoomNativeControlFactory) {
        let libraries = LoomLibraries([LoomTelegramLibraries.encryptedExport])
        let viewerURL = folderURL.appendingPathComponent(EncryptedWebExport.viewerFileName)
        weak var window = window ?? context?.window
        libraries.implementSource("encryptedExport.state") { _, _, update in
            let disposable = (box.copiedSignal |> deliverOnMainQueue).start(next: { copied in
                update(.record([
                    "ready": .bool(true),
                    "copied": .bool(copied),
                    "viewerName": .string(EncryptedWebExport.viewerFileName),
                    "dataFolderName": .string(EncryptedWebExport.dataFolderName)
                ]))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("encryptedExport.copyPassword") { _, _ in
            box.copy()
        }
        libraries.implementAction("encryptedExport.openInBrowser") { _, _ in
            openInDefaultBrowser(viewerURL)
        }
        libraries.implementAction("encryptedExport.showInFinder") { _, _ in
            NSWorkspace.shared.activateFileViewerSelecting([viewerURL])
        }
        libraries.implementAction("encryptedExport.confirmClose") { args, call in
            let event = args[0].text
            guard let window = window ?? (call.origin as? NSView)?.window as? Window else {
                call.send(event, [.string("cancel")])
                return
            }
            var answered = false
            verifyAlert_button(for: window, header: args[1].text, information: args[2].text, ok: args[3].text, option: args[4].text, successHandler: { result in
                answered = true
                call.send(event, [.string(result == .basic ? "copy" : "close")])
            }, onDeinit: {
                if !answered { call.send(event, [.string("cancel")]) }
            })
        }
        let media: LoomNativeControlFactory = { element, _ in
            guard element.style.image == "export:password" else { return nil }
            return PasswordTextControl(box: box)
        }
        return (libraries, media)
    }

    final class PasswordTextControl: Control, LoomNativeControl {
        private static let inkInset = CGSize(width: 2, height: 3)
        private static let document = Document(
            state: [StateSlot(name: "content", initial: .list([]))],
            exprs: [Expr(code: [.slot(0)])],
            nodes: [Node(kind: .text, props: [
                Prop(.spans, .expr(0)),
                Prop(.paddingH, .constant(.int(2))),
                Prop(.paddingV, .constant(.int(3))),
                Prop(.selectable, .constant(.bool(true))),
                Prop(.accessibilityRole, .constant(.string("none")))
            ])]
        )

        private let box: ExportPasswordBox
        private let registry: LoomHostText
        private let caption: LoomView
        private var isRevealed: Bool
        private var isContextClick = false
        private var dust: InvisibleInkDustView?
        private var spoilerRect: CGRect?
        private var color: NSColor?
        private var measuredWidth: CGFloat?
        private var textSize = CGSize.zero

        var view: NSView { self }

        init(box: ExportPasswordBox) {
            self.box = box
            isRevealed = box.revealed
            let registry = LoomHostText(limit: 1, keepsTextForRegistration: true)
            self.registry = registry
            caption = LoomView(document: Self.document, frame: .zero, trust: .app, rendersInitially: false, hostTextRegistry: registry)
            super.init(frame: .zero)
            clipsToBounds = false
            caption.backgroundToken = "clear"
            caption.copyText = { [weak box] text in
                guard let box else { return false }
                box.copySelection(text)
                return true
            }
            addSubview(caption)
        }

        required init(frame frameRect: CGRect) { fatalError("init(frame:) has not been implemented") }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {
            let color = NSColor(cgColor: theme.color(element.effectiveForeground, default: "text"))
            if self.color != color {
                self.color = color
                measuredWidth = nil
                isRevealed = box.revealed
            }
            caption.theme.colors["selection"] = presentation.colors.selectText.cgColor
        }

        func frame(for rect: CGRect) -> CGRect {
            guard let color else { return rect }
            let width = max(0, rect.width)
            if measuredWidth != width {
                measuredWidth = width
                updateCaption(color: color, width: width)
            }
            return CGRect(origin: CGPoint(x: rect.minX, y: rect.minY + round((rect.height - textSize.height) / 2)), size: textSize)
        }

        private func updateCaption(color: NSColor, width: CGFloat, animated: Bool = false) {
            let text = NSAttributedString(string: box.password, attributes: [.font: NSFont.code(18), .foregroundColor: color, .kern: 1.5])
            let shaped = TextSystem.shapeAttributedText(text, maxWidth: width, alignment: .leading, lineLimit: 1)
            let layout = shaped.flatMap { shape in
                if isRevealed { return shape }
                let decoration = LoomHostTextDecoration(bounds: CGRect(origin: .zero, size: shape.size), cost: 0,
                                                        clipsGlyphsToSelection: true) { _, _, draw in draw() }
                return LoomHostTextLayout(lines: shape.lines, origins: shape.origins, size: shape.size, lineHeight: shape.lineHeight,
                                          string: text, paletteIdentity: shape.paletteIdentity, supported: shape.supported, decoration: decoration)
            }
            textSize = shaped?.size ?? .zero
            var content = Value.list([])
            if let layout, let line = layout.lines.first, let origin = layout.origins.first {
                let generation = registry.register("caption", layout.withFixedColors())
                content = .list([.record(["text": .string(""), "host": .string("caption"), "gen": .int(Int(generation))])])
                var descent: CGFloat = 0
                var leading: CGFloat = 0
                CTLineGetTypographicBounds(line, nil, &descent, &leading)
                let end = CTLineGetOffsetForStringIndex(line, text.length, nil)
                spoilerRect = CGRect(x: origin.x, y: origin.y - layout.lineHeight + 2, width: end, height: layout.lineHeight + ceil(descent - leading))
            } else {
                registry.unregister("caption")
                spoilerRect = nil
            }
            caption.nativeParagraphAttributedText = text
            caption.performPresentationUpdate {
                caption.frame = CGRect(origin: .zero, size: textSize).insetBy(dx: -Self.inkInset.width, dy: -Self.inkInset.height)
                caption.runtime.set("content", content)
            }
            caption.updateNow()
            if !isRevealed, let rect = spoilerRect {
                let ink = dust ?? InvisibleInkDustView()
                if dust == nil {
                    addSubview(ink)
                    dust = ink
                }
                ink.frame = rect
                let bounds = CGRect(origin: .zero, size: rect.size)
                ink.update(size: rect.size, color: color, textColor: color, rects: [bounds], wordRects: [bounds.insetBy(dx: 2, dy: 2)])
            } else {
                showCaption(animated: animated)
            }
        }

        private func showCaption(animated: Bool) {
            if animated {
                caption.layer?.animateAlpha(from: 0, to: 1, duration: 0.2, timingFunction: .easeInEaseOut)
            }
            if let dust {
                performSubviewRemoval(dust, animated: animated)
                self.dust = nil
            }
        }

        private func canReveal(at point: CGPoint) -> Bool {
            guard !isRevealed, let spoilerRect, spoilerRect.contains(point) else { return false }
            guard let selection = caption.selectedTextRange, let line = registry.entry("caption")?.layout.lines.first else { return true }
            let x = point.x - spoilerRect.minX
            let leftEnd = CTLineGetOffsetForStringIndex(line, selection.lowerBound, nil)
            let rightStart = CTLineGetOffsetForStringIndex(line, selection.upperBound, nil)
            return x < leftEnd || (x >= min(rightStart, spoilerRect.width) && x < max(rightStart, spoilerRect.width))
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            super.hitTest(point) == nil ? nil : self
        }

        override func mouseDown(with event: NSEvent) {
            isContextClick = event.modifierFlags.contains(.control)
            if isContextClick {
                rightMouseDown(with: event)
            } else {
                caption.mouseDown(with: event)
            }
        }

        override func mouseDragged(with event: NSEvent) {
            if !isContextClick {
                caption.mouseDragged(with: event)
            }
        }

        override func mouseUp(with event: NSEvent) {
            let wasContextClick = isContextClick
            isContextClick = false
            guard !wasContextClick else { return }
            if canReveal(at: convert(event.locationInWindow, from: nil)) {
                isRevealed = true
                box.reveal()
                if let color, let measuredWidth {
                    updateCaption(color: color, width: measuredWidth, animated: true)
                }
            } else {
                caption.mouseUp(with: event)
            }
        }

        override func rightMouseDown(with event: NSEvent) {
            guard userInteractionEnabled, mouseInside(), let element = caption.elements(where: { $0.kind == .text }).first else {
                super.rightMouseDown(with: event)
                return
            }
            if caption.selectedText == nil {
                let point = caption.convert(event.locationInWindow, from: nil)
                if let range = caption.nativeParagraphWordRange(at: point) {
                    caption.setTextSelection(element, range)
                }
            }
            let selection = caption.selectedText
            let menu = ContextMenu()
            menu.addItem(ContextMenuItem(localizedString("Text.Copy"), handler: { [weak self] in
                if let self, let selection { box.copySelection(selection) }
            }, itemImage: TextView.context_copy_animation))
            AppMenu.show(menu: menu, event: event, for: self)
        }

        private func updateCursor(_ event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            let cursor: NSCursor = mouseInside() ? (canReveal(at: point) ? .pointingHand : .iBeam) : .arrow
            cursor.set()
        }

        override func mouseMoved(with event: NSEvent) { updateCursor(event) }
        override func mouseEntered(with event: NSEvent) { updateCursor(event) }
        override func mouseExited(with event: NSEvent) { updateCursor(event) }
        override func cursorUpdate(with event: NSEvent) { updateCursor(event) }

        private var spokenPassword: String? {
            guard NSWorkspace.shared.isVoiceOverEnabled, textSize != .zero else { return nil }
            let label = L.encryptedExport.exportPassword
            return label.isEmpty ? box.password : label + ", " + box.password
        }

        override func isAccessibilityElement() -> Bool {
            TGUIKitAccessibility.isEnabled && !isAccessibilityDecorative && !TGUIKitAccessibility.isVisuallyHidden(self) && spokenPassword != nil
        }

        override func accessibilityRole() -> NSAccessibility.Role? {
            TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
        }

        override func accessibilityLabel() -> String? { nil }
        override func accessibilityValue() -> Any? { spokenPassword }
        override func accessibilityChildren() -> [Any]? { nil }
        override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
            if selector == #selector(accessibilityPerformPress) {
                return !TGUIKitAccessibility.isEnabled || userInteractionEnabled
            }
            return super.isAccessibilitySelectorAllowed(selector)
        }
    }
}
