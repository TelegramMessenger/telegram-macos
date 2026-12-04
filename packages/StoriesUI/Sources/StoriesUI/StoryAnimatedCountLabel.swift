import AppKit
import LoomUI
import TGUIKit

final class StoryAnimatedCountLabel: View {
    private struct Segment {
        let slot: Int
        let text: NSAttributedString
        let layout: LoomHostTextLayout
    }

    private static let duration: TimeInterval = 0.4

    private var segments: [Segment] = []
    private var labels: [Int: StoryCountLabel] = [:]
    private var previousNumber = 0
    private var digitWidth: (font: NSFont, width: CGFloat)?

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !isHidden && !segments.isEmpty
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
    }

    override func accessibilityValue() -> Any? {
        TGUIKitAccessibility.isEnabled ? segments.map(\.text.string).joined() : super.accessibilityValue()
    }

    override func accessibilityChildren() -> [Any]? {
        TGUIKitAccessibility.isEnabled ? [] : super.accessibilityChildren()
    }

    func update(_ count: Int, font: NSFont, color: NSColor, animated: Bool) -> CGSize {
        removeFinishedLabels(animated: animated)
        let exact = String(count)
        let display = count.prettyNumber
        let numeric = display == exact
        let strings = numeric ? display.map(String.init) : [display]
        let next: [Segment] = strings.enumerated().compactMap { position, string in
            let slot = numeric ? position + 1 : 0
            let text = NSAttributedString.initialize(string: string, color: color, font: font)
            if let retained = segments.first(where: { $0.slot == slot && $0.text == text }) {
                return retained
            }
            guard let layout = TextSystem.shapeAttributedText(text, maxWidth: .greatestFiniteMagnitude, alignment: .center, lineLimit: 1) else { return nil }
            return Segment(slot: slot, text: text, layout: layout)
        }
        let currentNumber = numeric ? count : 0
        let movesUp = currentNumber < previousNumber
        previousNumber = currentNumber

        let incoming = Dictionary(uniqueKeysWithValues: next.map { ($0.slot, $0) })
        var replaced = Set<Int>()
        for segment in segments {
            let replacement = incoming[segment.slot]
            guard replacement?.text != segment.text, let label = labels.removeValue(forKey: segment.slot) else { continue }
            if animated {
                if replacement != nil {
                    replaced.insert(segment.slot)
                }
                remove(label, slide: replacement.map { $0.slot > 0 } ?? false, movesUp: movesUp)
            } else {
                label.removeFromSuperview()
            }
        }
        segments = next

        let widestDigit = numeric ? reservedDigitWidth(font) : 0
        var origin = CGPoint.zero
        var size = CGSize.zero
        for segment in next {
            let bounds = segment.layout.size
            if let label = labels[segment.slot] {
                let old = label.frame.origin
                if old != origin {
                    label.setFrameOrigin(origin)
                    if animated {
                        label.layer?.animatePosition(from: CGPoint(x: old.x - origin.x, y: old.y - origin.y), to: .zero,
                                                     timingFunction: .spring, removeOnCompletion: true, additive: true)
                    }
                }
            } else {
                let label = StoryCountLabel(frame: .zero)
                label.userInteractionEnabled = false
                label.isAccessibilityDecorative = true
                labels[segment.slot] = label
                label.update(segment.text, layout: segment.layout, immediately: true)
                label.setFrameOrigin(origin)
                addSubview(label)
                if animated {
                    if segment.slot > 0, replaced.contains(segment.slot) {
                        let start = origin.offsetBy(dx: 0, dy: movesUp ? bounds.height : -bounds.height)
                        label.layer?.animatePosition(from: start, to: origin, timingFunction: .spring)
                    }
                    label.layer?.animateAlpha(from: 0, to: 1, duration: Self.duration)
                }
            }
            origin.x += bounds.width
            size.width += max(widestDigit, bounds.width)
            size.height = max(size.height, bounds.height)
        }
        return size
    }

    private func reservedDigitWidth(_ font: NSFont) -> CGFloat {
        if let digitWidth, digitWidth.font === font {
            return digitWidth.width
        }
        let width = (0...9).reduce(CGFloat.zero) { previous, digit in
            let text = NSAttributedString.initialize(string: String(digit), font: font)
            let size = TextSystem.shapeAttributedText(text, maxWidth: .greatestFiniteMagnitude, alignment: .center, lineLimit: 1)?.size ?? .zero
            return max(previous, size.width)
        }
        digitWidth = (font, width)
        return width
    }

    private func removeFinishedLabels(animated: Bool) {
        let active = Set(labels.values.map(ObjectIdentifier.init))
        for case let view as StoryCountLabel in subviews where !active.contains(ObjectIdentifier(view)) {
            if !animated || (view.layer?.animationKeys() ?? []).isEmpty {
                view.layer?.removeAllAnimations()
                view.removeFromSuperview()
            }
        }
    }

    private func remove(_ label: StoryCountLabel, slide: Bool, movesUp: Bool) {
        label.layer?.animateAlpha(from: 1, to: 0, duration: Self.duration - 0.1, timingFunction: .spring,
                                  removeOnCompletion: false, completion: { [weak label] _ in label?.removeFromSuperview() })
        if slide {
            let start = label.frame.origin
            let end = start.offsetBy(dx: 0, dy: movesUp ? -label.frame.height : label.frame.height)
            label.layer?.animatePosition(from: start, to: end, timingFunction: .spring, removeOnCompletion: false)
        }
    }
}
