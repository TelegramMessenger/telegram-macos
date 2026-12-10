import Foundation
import Cocoa
import TelegramCore
import SwiftSignalKit
import Postbox
import TGUIKit
import TelegramContext
import TelegramTheme
import TelegramIconsTheme
import TelegramMediaImages
import Localization
import InlineMediaGrid
import InputDataUI
import LoomCore
import LoomUI

class StorageMediaCell : MediaCell {
    private final class SizeLabel: Control {
        private static let document = try? LoomScreenSource.bundled(id: "storage.media-size", bundle: .module).bundledDocument()

        private let hostText: LoomHostText
        private let loom: LoomView?
        private var spokenValue: String?

        required init(frame frameRect: NSRect) {
            let hostText = LoomHostText(limit: 1, keepsTextForRegistration: true)
            self.hostText = hostText
            loom = Self.document.map { LoomView(document: $0, trust: .app, rendersInitially: false, hostTextRegistry: hostText) }
            super.init(frame: frameRect)
            userInteractionEnabled = false
            clipsToBounds = false
            if let loom {
                loom.backgroundToken = "clear"
                loom.acceptsFocus = false
                loom.clipsToBounds = false
                addSubview(loom)
            }
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(_ layout: LoomHostTextLayout?) {
            let value = layout?.string as String?
            guard value != spokenValue else { return }
            spokenValue = value
            setFrameSize(layout?.size ?? .zero)
            guard let loom else { return }
            let content: [Value]
            if let layout, let value {
                let generation = hostText.register("size", layout.withPaletteIdentity(loom.theme.identity))
                content = [.record(["text": .string(value), "host": .string("size"), "gen": .int(Int(generation))])]
            } else {
                hostText.unregister("size")
                content = []
            }
            loom.performPresentationUpdate {
                loom.frame = bounds
                loom.runtime.set("smoothText", .bool(backingScaleFactor == 1))
                loom.runtime.set("content", .list(content))
            }
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            loom?.runtime.set("smoothText", .bool(backingScaleFactor == 1))
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            let hit = super.hitTest(point)
            return loom != nil && hit === loom ? self : hit
        }

        override func isAccessibilityElement() -> Bool {
            TGUIKitAccessibility.isEnabled && !isAccessibilityDecorative && !TGUIKitAccessibility.isVisuallyHidden(self) && spokenValue != nil
        }

        override func accessibilityRole() -> NSAccessibility.Role? {
            TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
        }

        override func accessibilityLabel() -> String? { nil }
        override func accessibilityValue() -> Any? { spokenValue }

        override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
            if selector == #selector(accessibilityPerformPress), TGUIKitAccessibility.isEnabled { return false }
            return super.isAccessibilitySelectorAllowed(selector)
        }
    }

    private class Accessory : View {
        private let textView = SizeLabel(frame: .zero)
        private var playable: ImageView?
        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            addSubview(textView)
            self.backgroundColor = NSColor.black.withAlphaComponent(0.8)
        }
        
        required convenience init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        override func layout() {
            super.layout()
            self.updateLayout(size: self.frame.size, transition: .immediate)
        }
        
        func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
            if let view = self.playable {
                transition.updateFrame(view: view, frame: view.centerFrameY(x: 5, addition: -3))
                transition.updateFrame(view: textView, frame: textView.centerFrameY(x: 10 + 9))
            } else {
                transition.updateFrame(view: textView, frame: textView.centerFrame())
            }
        }
        
        func update(text: LoomHostTextLayout?, playable: Bool, transition: ContainedViewLayoutTransition) {
            textView.update(text)
            if playable {
                let isNew: Bool
                let current: ImageView
                if let view = self.playable {
                    current = view
                    isNew = false
                } else {
                    current = ImageView()
                    current.isAccessibilityDecorative = true
                    self.playable = current
                    addSubview(current)
                    isNew = true
                }
                current.image = theme.icons.storage_media_play
                current.sizeToFit()
                if isNew {
                    current.centerY(x: 5, addition: -3)
                    if transition.isAnimated {
                        current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                    }
                }
            } else if let view = self.playable {
                self.playable = nil
                performSubviewRemoval(view, animated: transition.isAnimated)
            }
            self.updateLayout(size: frame.size, transition: transition)
        }
    }
    
    private let accessory: Accessory = Accessory(frame: .zero)
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(accessory)
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func layout() {
        super.layout()
        self.updateLayout(size: frame.size, transition: .immediate)
    }
    
    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(view: accessory, frame: NSMakeRect(size.width - accessory.frame.width - 3, size.height - accessory.frame.height - 3, accessory.frame.width, accessory.frame.height))
    }
    
    func updateSize(_ text: LoomHostTextLayout?, playable: Bool, animated: Bool) {
        
        let transition: ContainedViewLayoutTransition
        if animated {
            transition = .animated(duration: 0.2, curve: .easeOut)
        } else {
            transition = .immediate
        }
        
        let labelSize = text?.size ?? .zero
        let size = NSSize(width: labelSize.width + (playable ? 24 : 10), height: labelSize.height + 6)
        
        let rect = CGRect(origin: NSMakePoint(frame.width - accessory.frame.width - 3, frame.height - accessory.frame.height - 3), size: size)
        
        transition.updateFrame(view: accessory, frame: rect)
        
        accessory.update(text: text, playable: playable, transition: transition)
        accessory.layer?.cornerRadius = size.height / 2
        self.updateLayout(size: frame.size, transition: transition)
    }
}
