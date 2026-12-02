import Cocoa
import TGUIKit
    class ActionView : Control {
        private var glassView: LiquidGlassView?
        private let textView: InteractiveTextView = InteractiveTextView()
        private let imageView = ImageView()
        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            textView.userInteractionEnabled = false
            textView.textView.isSelectable = false
            addSubview(textView)
            addSubview(imageView)
            imageView.isAccessibilityDecorative = true
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func set(item: HeaderItem.ActionItem, tintColor: NSColor?, useGlass: Bool) {
            if useGlass {
                let glass: LiquidGlassView
                if let existing = self.glassView {
                    glass = existing
                } else {
                    glass = LiquidGlassView(frame: bounds, cornerRadius: 20, hasShadow: true, hasBorder: true, forceAppearance: .forceLight)
                    self.glassView = glass
                    addSubview(glass, positioned: .below, relativeTo: nil)
                }
                glass.customTint = tintColor
                self.background = .clear
                self.layer?.cornerRadius = 0
                self.layer?.masksToBounds = false
                self.stretchReferenceView = glass
            } else {
                self.glassView?.removeFromSuperview()
                self.glassView = nil
                self.stretchReferenceView = nil
                let foreground: NSColor = (tintColor?.lightness ?? 1.0) > 0.8 ? .black : .white
                self.background = foreground.withAlphaComponent(0.2)
                self.layer?.cornerRadius = 20
            }
            self.textView.set(text: item.title, context: item.context)
            self.setAccessibilityLabel(item.title.attributedString.string)
            self.imageView.image = item.image
            self.imageView.sizeToFit()

            setSingle(handler: { [weak item] _ in
                item?.action()
            }, for: .Click)

            needsLayout = true
        }

        override func layout() {
            super.layout()

            glassView?.frame = bounds
            glassView?.updateLayout(size: bounds.size, transition: .immediate)
            imageView.centerX(y: 5)
            textView.centerX(y: frame.height - textView.frame.height - 10)
        }
    }
    
struct QrStudioGlassAppearance: Equatable {
    let tintColor: NSColor

    var isDark: Bool {
        return self.tintColor.lightness <= 0.8
    }

    var iconColor: NSColor {
        return self.isDark ? .white : .black
    }
}

final class QrStudioGlassButtonView: Control {
    var action: ((NSView) -> Void)?

    private var appliedAppearance: QrStudioGlassAppearance?
    private var appliedIcon: CGImage?
    private var appliedSize: CGSize?
    private var visuals = QrStudioStageStack<ImageButton>()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.layer?.masksToBounds = false
        self.set(handler: { [weak self] control in
            self?.action?(control)
        }, for: .Click)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(size: CGSize, appearance: QrStudioGlassAppearance, icon: CGImage?, reveal: QrStudioAppearanceReveal?, transition: ContainedViewLayoutTransition) {
        let sizeChanged = self.appliedSize != size
        self.appliedSize = size
        if sizeChanged, let top = self.visuals.layers.last {
            top.item.layer?.mask = nil
            top.item.layer?.removeAllAnimations()
            self.revealCompleted(id: top.id)
        }
        for visual in self.visuals.layers {
            visual.item.frame = CGRect(origin: .zero, size: size)
            visual.item.glassSize = size
        }

        if self.appliedAppearance != appearance {
            let hadAppearance = self.appliedAppearance != nil
            self.appliedAppearance = appearance
            self.appliedIcon = icon
            let visual = ImageButton(frame: CGRect(origin: .zero, size: size))
            visual.isEventLess = true
            visual.isAccessibilityDecorative = true
            visual.userInteractionEnabled = false
            visual.autohighlight = false
            visual.setGlassEffect(size: size, tintColor: appearance.tintColor, forceAppearance: .forceLight, interactive: false)
            self.updateIcon(visual, icon: icon, appearance: appearance)
            self.addSubview(visual)
            visual.layoutSubtreeIfNeeded()
            self.interactiveGlassView = visual
            let id = self.visuals.push(visual)

            guard hadAppearance, !sizeChanged, self.window != nil, let layer = visual.layer else {
                self.revealCompleted(id: id)
                return
            }
            if let reveal = reveal, let superview = self.superview {
                let frame = superview.convert(self.bounds, from: self)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                CATransaction.setCompletionBlock { [weak self, weak layer] in
                    layer?.mask = nil
                    self?.revealCompleted(id: id)
                }
                layer.mask = reveal.makeMask(frame: frame)
                CATransaction.commit()
            } else if transition.isAnimated {
                layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.45, completion: { [weak self] _ in
                    self?.revealCompleted(id: id)
                })
            } else {
                self.revealCompleted(id: id)
            }
        } else if self.appliedIcon !== icon, let visual = self.visuals.layers.last?.item {
            self.appliedIcon = icon
            self.updateIcon(visual, icon: icon, appearance: appearance)
        }
    }

    private func updateIcon(_ visual: ImageButton, icon: CGImage?, appearance: QrStudioGlassAppearance) {
        if let icon = icon, let tinted = qrStudioTinted(icon, color: appearance.iconColor) {
            visual.set(image: tinted, for: .Normal)
        } else {
            visual.removeImage(for: .Normal)
        }
    }

    private func revealCompleted(id: Int) {
        let removed = Set(self.visuals.revealCompleted(id: id))
        guard !removed.isEmpty else {
            return
        }
        let remaining = Set(self.visuals.layers.map { ObjectIdentifier($0.item) })
        for view in self.subviews where !remaining.contains(ObjectIdentifier(view)) {
            view.removeFromSuperview()
        }
    }
}
struct QrStudioStageStack<Item> {
    private(set) var layers: [(id: Int, item: Item)] = []
    private var serial = 0

    mutating func push(_ item: Item) -> Int {
        self.serial += 1
        self.layers.append((self.serial, item))
        return self.serial
    }

    mutating func replaceTop(_ item: Item) {
        guard !self.layers.isEmpty else {
            return
        }
        self.layers[self.layers.count - 1].item = item
    }

    mutating func revealCompleted(id: Int) -> [Int] {
        guard let index = self.layers.firstIndex(where: { $0.id == id }) else {
            return []
        }
        let removed = self.layers[0 ..< index].map { $0.id }
        self.layers.removeFirst(index)
        return removed
    }
}

