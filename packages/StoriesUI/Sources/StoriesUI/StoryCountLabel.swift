import AppKit
import CoreText
import InputDataUI
import LoomCore
import LoomUI
import TGUIKit

final class StoryCountLabel: Control {
    private let registry: LoomHostText
    private let loom: LoomView?
    private var spokenText: String?
    private var countText = ""
    private var selectedCountText: String?

    required init(frame frameRect: NSRect) {
        let registry = LoomHostText(limit: 1)
        self.registry = registry
        if let document = try? LoomScreenSource.bundled(id: "stories.viewer.count-label", bundle: .module).bundledDocument() {
            let view = LoomView(document: document, frame: NSRect(origin: .zero, size: frameRect.size), trust: .app, hostTextRegistry: registry)
            view.backgroundToken = "clear"
            view.acceptsFocus = false
            loom = view
        } else {
            loom = nil
        }
        super.init(frame: frameRect)
        if let loom {
            addSubview(loom)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(_ attributed: NSAttributedString, layout: LoomHostTextLayout?, immediately: Bool) {
        if countText != attributed.string {
            countText = attributed.string
            selectedCountText = nil
        }
        let value = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(attributed))
        spokenText = value.isEmpty ? nil : value
        guard let loom else {
            setFrameSize(.zero)
            return
        }
        let content: [Value]
        if let layout {
            let generation = registry.register("count", layout.withPaletteIdentity(loom.theme.identity))
            content = [.record([
                "text": .string(attributed.string), "host": .string("count"), "gen": .int(Int(generation)),
            ])]
        } else {
            registry.unregister("count")
            content = []
        }
        loom.performPresentationUpdate {
            setFrameSize(layout?.size ?? .zero)
            loom.frame = bounds
            loom.runtime.set("content", .list(content))
            if immediately {
                loom.updateNow()
            }
        }
    }

    override func layout() {
        super.layout()
        loom?.frame = bounds
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return loom != nil && hit === loom ? self : hit
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard userInteractionEnabled, mouseInside(), let layout = registry.layout("count") else {
            super.rightMouseDown(with: event)
            return
        }
        if selectedCountText == nil {
            selectedCountText = countWord(at: convert(event.locationInWindow, from: nil), layout: layout)
        }
        let text = selectedCountText
        let menu = ContextMenu()
        menu.addItem(ContextMenuItem(localizedString("Text.Copy"), handler: { [weak self] in
            if self != nil, let text {
                LoomView.copyPlainText(text)
            }
        }, itemImage: TextView.context_copy_animation))
        AppMenu.show(menu: menu, event: event, for: self)
    }

    private func countWord(at point: CGPoint, layout: LoomHostTextLayout) -> String? {
        guard let line = layout.lines.first, let origin = layout.origins.first else { return nil }
        let x = point.x - origin.x
        guard x < CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) else { return nil }
        let text = layout.string
        let index = min(CTLineGetStringIndexForPosition(line, CGPoint(x: x, y: 0)), text.length - 1)
        guard index >= 0 else { return nil }
        let character = text.substring(with: NSRange(location: index, length: 1))
        let separators = CharacterSet.alphanumerics.inverted
        guard character.rangeOfCharacter(from: separators) == nil else { return character }
        let left = text.rangeOfCharacter(from: separators, options: .backwards, range: NSRange(location: 0, length: index))
        let rightStart = index + 1
        let right = text.rangeOfCharacter(from: separators, range: NSRange(location: rightStart, length: text.length - rightStart))
        let start = left.location == NSNotFound ? 0 : NSMaxRange(left)
        let end = right.location == NSNotFound ? text.length : right.location
        return text.substring(with: NSRange(location: start, length: end - start))
    }

    override func cursorUpdate(with event: NSEvent) {
        if userInteractionEnabled {
            NSCursor.arrow.set()
        } else {
            super.cursorUpdate(with: event)
        }
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !isAccessibilityDecorative && !TGUIKitAccessibility.isVisuallyHidden(self) && spokenText != nil
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
    }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(accessibilityPerformPress) {
            return !TGUIKitAccessibility.isEnabled || userInteractionEnabled
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }

    override func accessibilityLabel() -> String? { nil }
    override func accessibilityValue() -> Any? { spokenText }
}
