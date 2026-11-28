import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramTheme
import ChatModeTypes

final class ChatInputChipsView: View {
    static let height: CGFloat = 38

    private final class ChipView: Control {
        let textView = TextView()
        let iconView = ImageView()
        var chip: ChatCustomInputChip?

        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            scaleOnClick = true
            layer?.cornerRadius = 14
            textView.userInteractionEnabled = false
            textView.isSelectable = false
            iconView.isAccessibilityDecorative = true
            addSubview(iconView)
            addSubview(textView)
            set(handler: { [weak self] _ in
                self?.updateBackground()
            }, for: .Hover)
            set(handler: { [weak self] _ in
                self?.updateBackground()
            }, for: .Normal)
            set(handler: { [weak self] _ in
                if let toggle = self?.chip?.toggle {
                    toggle()
                } else {
                    _ = self?.accessibilityPerformShowMenu()
                }
            }, for: .SingleClick)
        }

        required convenience init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func updateBackground() {
            let alpha: CGFloat = controlState == .Hover ? 0.2 : 0.12
            backgroundColor = (chip?.isOn == true ? theme.colors.accent : theme.colors.grayText).withAlphaComponent(alpha)
        }

        func update(_ chip: ChatCustomInputChip) {
            self.chip = chip
            let color = chip.isOn ? theme.colors.accent : theme.colors.text
            let layout = TextViewLayout(.initialize(string: chip.title, color: color, font: .medium(.text)), maximumNumberOfLines: 1, truncationType: .end)
            layout.measure(width: 180)
            textView.update(layout)
            iconView.image = chip.symbol.flatMap { ChatInputChipsView.symbol($0, color: color, size: 12) }
            iconView.sizeToFit()
            iconView.isHidden = iconView.image == nil
            let iconWidth = iconView.isHidden ? 0 : iconView.frame.width + 6
            setFrameSize(NSMakeSize(12 + iconWidth + layout.layoutSize.width + 12, 28))
            updateBackground()
            setAccessibilityLabel(chip.title)
            if chip.toggle != nil {
                setAccessibilityRole(.checkBox)
                setAccessibilityValue(chip.isOn ? 1 : 0)
            }
            guard chip.toggle == nil else {
                contextMenu = nil
                return
            }
            contextMenu = { [weak self] in
                guard let chip = self?.chip else {
                    return nil
                }
                let menu = ContextMenu()
                for item in chip.menu() {
                    menu.addItem(item)
                }
                return menu
            }
        }

        override func layout() {
            super.layout()
            var x: CGFloat = 12
            if !iconView.isHidden {
                iconView.setFrameOrigin(NSMakePoint(x, floor((frame.height - iconView.frame.height) / 2)))
                x += iconView.frame.width + 6
            }
            textView.setFrameOrigin(NSMakePoint(x, floor((frame.height - textView.frame.height) / 2)))
        }
    }

    private let attachButton = ImageButton()
    private var chipViews: [ChipView] = []
    private(set) var chips: [ChatCustomInputChip] = []

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEventLess = true
        attachButton.autohighlight = false
        attachButton.scaleOnClick = true
        addSubview(attachButton)
        updateLocalizationAndTheme(theme: theme)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setAttachMenu(_ menu: (() -> ContextMenu?)?, accessibilityLabel: String?) {
        attachButton.contextMenu = menu
        attachButton.setAccessibilityLabel(accessibilityLabel)
    }

    static func symbol(_ name: String, color: NSColor, size: CGFloat, weight: NSFont.Weight = .medium) -> CGImage? {
        guard #available(macOS 11.0, *), let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: weight)) else {
            return nil
        }
        return image.precomposed(color)
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        attachButton.set(image: TelegramTheme.theme.icons.chat_input_attach, for: .Normal)
        attachButton.sizeToFit(NSZeroSize, NSMakeSize(32, 32), thatFit: true)
        let current = chips
        chips = []
        update(current)
    }

    func update(_ chips: [ChatCustomInputChip]) {
        guard chips != self.chips else {
            return
        }
        self.chips = chips
        while chipViews.count > chips.count {
            chipViews.removeLast().removeFromSuperview()
        }
        while chipViews.count < chips.count {
            let view = ChipView(frame: .zero)
            addSubview(view)
            chipViews.append(view)
        }
        for (view, chip) in zip(chipViews, chips) {
            view.update(chip)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        attachButton.setFrameOrigin(NSMakePoint(2, floor((frame.height - attachButton.frame.height) / 2)))
        var x = attachButton.frame.maxX + 4
        for view in chipViews {
            view.setFrameOrigin(NSMakePoint(x, floor((frame.height - view.frame.height) / 2)))
            x = view.frame.maxX + 6
        }
    }
}
