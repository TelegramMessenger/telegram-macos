import Cocoa
import TGUIKit
import TelegramCore
import TelegramTheme


public final class PeerInfoMusicView : View {
    public static func height(colorful: Bool) -> CGFloat {
        return colorful ? 24 : 20
    }
    private let textView: TextView = TextView()
    private var compact = false
    public private(set) var contentWidth: CGFloat = 0
    private var titleFont: NSFont = .semibold(.short)
    private let chevron = ImageView()
    private let imageView = ImageView()
    private let container = View()
    private var glassView: LiquidGlassView?
    public let control = Control()
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(control)
        control.addSubview(container)
        container.addSubview(textView)
        container.addSubview(chevron)
        container.addSubview(imageView)

        textView.userInteractionEnabled = false
        textView.isSelectable = false
        textView.isAccessibilityDecorative = true
        chevron.isAccessibilityDecorative = true
        imageView.isAccessibilityDecorative = true
        
        control.scaleOnClick = true
        
        
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public func update(file: TelegramMediaFile, primaryText: NSColor, secondaryText: NSColor, backgroundColor: NSColor, colorfull: Bool, compact: Bool = false, overPhoto: Bool = false) {
        var t:String = "Unknown Track"
        var p:String = "Unknown Performer"
        
        
        

        
        self.compact = compact
        self.backgroundColor = !compact && colorfull ? backgroundColor : .clear
        chevron.isHidden = compact
        if compact {
            let appearance: LiquidGlassAppearance = colorfull || overPhoto ? .forceDark : theme.appearance.glassAppearance
            if glassView == nil {
                let glass = LiquidGlassView(frame: bounds, cornerRadius: 12, hasShadow: false, hasBorder: true, tintAlpha: 0.2, forceAppearance: appearance)
                glass.isEventLess = true
                addSubview(glass, positioned: .below, relativeTo: control)
                glassView = glass
                control.stretchTransformView = self
                control.stretchReferenceView = glass
            }
            glassView?.forceAppearance = appearance
            glassView?.customTint = overPhoto ? NSColor.black.withAlphaComponent(0.1) : (colorfull ? backgroundColor : nil)
        } else {
            control.stretchReferenceView = nil
            control.stretchTransformView = nil
            glassView?.removeFromSuperview()
            glassView = nil
        }
        
        for attribute in file.attributes {
            if case let .Audio(_, _, title, performer, _) = attribute {
                if let title {
                    t = title
                }
                if let performer {
                    p = performer
                }
                break
            }
        }
        
        titleFont = colorfull ? .semibold(.short) : .semibold(.text)
        let attr = NSMutableAttributedString()
        attr.append(string: t, color: primaryText, font: titleFont)
        attr.append(string: " - ", color: secondaryText, font: colorfull ? .normal(.short) : .normal(.text))
        attr.append(string: p, color: secondaryText, font: colorfull ? .normal(.short) : .normal(.text))

        let textLayout = TextViewLayout(attr, maximumNumberOfLines: 1, alignment: .center)
        textLayout.measure(width: compact ? .greatestFiniteMagnitude : max(1, frame.width - 40))
        contentWidth = textLayout.layoutSize.width + 44
        
        self.textView.update(textLayout)
        control.setAccessibilityLabel(attr.string)
        
        if compact {
            imageView.image = generateImage(NSSize(width: 8, height: 12), contextGenerator: { size, context in
                context.clear(CGRect(origin: .zero, size: size))
                context.setFillColor(primaryText.cgColor)
                for (index, height) in [CGFloat(12), 8, 4].enumerated() {
                    let rect = CGRect(x: CGFloat(index) * 3, y: (12 - height) / 2, width: 2, height: height)
                    context.addPath(CGPath(roundedRect: rect, cornerWidth: 1, cornerHeight: 1, transform: nil))
                }
                context.fillPath()
            })
        } else {
            imageView.image = TelegramThemeHooks.shared.image(.iconPeerMusicWaveform).precomposed(primaryText)
        }
        imageView.sizeToFit()

        
        chevron.image = TelegramThemeHooks.shared.image(.iconPeerMusicChevron).precomposed(secondaryText)
        chevron.sizeToFit()
        
        needsLayout = true
    }
    
    func place(in frame: NSRect, transition: ContainedViewLayoutTransition) {
        if self.frame.isEmpty {
            self.frame = frame
            if transition.isAnimated {
                layer?.animateAlpha(from: 0, to: 1, duration: transition.duration, timingFunction: transition.timingFunction)
            }
        } else {
            transition.updateFrame(view: self, frame: frame)
        }
    }

    public override func layout() {
        super.layout()
        
        control.frame = bounds
        if compact {
            container.frame = bounds
            glassView?.frame = bounds
            glassView?.updateLayout(size: bounds.size, transition: .immediate)
            imageView.centerY(x: 14)
            textView.resize(max(1, frame.width - 44))
            textView.centerY(x: 30)
            return
        }
        textView.resize(max(1, frame.width - 60))
        
        container.setFrameSize(NSMakeSize(container.subviewsWidthSize.width + 6, frame.height))
        
        imageView.centerY(x: 0)
        textView.centerY(x: imageView.frame.maxX + 3)
        if let line = textView.textLayout?.lines.first {
            let glyphCenter = line.frame.minY - (titleFont.ascender + titleFont.descender) / 2
            textView.setFrameOrigin(NSMakePoint(textView.frame.minX, floorToScreenPixels(backingScaleFactor, frame.height / 2 - glyphCenter)))
        }
        chevron.centerY(x: textView.frame.maxX + 3)
        
        container.center()
    }
}
