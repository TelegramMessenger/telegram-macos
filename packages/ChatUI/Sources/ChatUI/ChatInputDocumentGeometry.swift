import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import InputDataUI
import InputTextView
import LoomCore
import LoomUI

struct ChatInputDocumentMotion: Equatable {
    var duration: Double
    var curve: String

    static let immediate = ChatInputDocumentMotion(duration: 0, curve: "easeOut")

    init(duration: Double, curve: String) {
        self.duration = duration
        self.curve = curve
    }

    init(_ transition: ContainedViewLayoutTransition) {
        let motion = ChatInputRootGlassLoomHost.Motion(transition)
        self.init(duration: motion.duration, curve: motion.curve)
    }

    static func curve(_ function: CAMediaTimingFunction?) -> String {
        guard let function else { return "linear" }
        var first: [Float] = [0, 0]
        var second: [Float] = [0, 0]
        function.getControlPoint(at: 1, values: &first)
        function.getControlPoint(at: 2, values: &second)
        func f(_ value: Float) -> String {
            let rounded = (Double(value) * 1_000_000).rounded() / 1_000_000
            return String(rounded)
        }
        return "cubic-bezier(\(f(first[0])), \(f(first[1])), \(f(second[0])), \(f(second[1])))"
    }

    static func remaining(_ animation: CAAnimation, now: CFTimeInterval) -> Double {
        let total = animation.duration
        guard animation.beginTime > 0 else { return total }
        return max(0, total - max(0, now - animation.beginTime))
    }

    static func of(_ animation: CAAnimation, now: CFTimeInterval = CACurrentMediaTime()) -> ChatInputDocumentMotion? {
        let duration = remaining(animation, now: now)
        guard duration > 0 else { return nil }
        if let spring = animation as? CASpringAnimation {
            return ChatInputDocumentMotion(duration: min(duration, spring.settlingDuration), curve: "cubic-bezier(0.5, 1.133333, 1, 1)")
        }
        return ChatInputDocumentMotion(duration: duration, curve: curve(animation.timingFunction))
    }

    var value: (d: Value, c: Value) {
        (.double(duration), .string(curve))
    }

    static func timing(_ curve: String) -> CAMediaTimingFunction {
        switch curve {
        case "linear":
            return CAMediaTimingFunction(name: .linear)
        case "easeIn":
            return CAMediaTimingFunction(name: .easeIn)
        case "easeInOut":
            return CAMediaTimingFunction(name: .easeInEaseOut)
        default:
            if curve.hasPrefix("cubic-bezier(") {
                let numbers = curve.dropFirst("cubic-bezier(".count).dropLast().split(separator: ",").compactMap { Float($0.trimmingCharacters(in: .whitespaces)) }
                if numbers.count == 4 {
                    return CAMediaTimingFunction(controlPoints: numbers[0], numbers[1], numbers[2], numbers[3])
                }
            }
            return CAMediaTimingFunction(name: .easeOut)
        }
    }
}

struct ChatInputDocumentFade: Equatable {
    var target: Double
    var from: Double?
    var motion: ChatInputDocumentMotion
}

enum ChatInputDocumentGeometry {
    static func motion(of view: NSView, upTo root: NSView, now: CFTimeInterval = CACurrentMediaTime()) -> ChatInputDocumentMotion? {
        var current: NSView? = view
        while let v = current, v !== root {
            if let layer = v.layer {
                for key in layer.animationKeys() ?? [] {
                    guard let animation = layer.animation(forKey: key) as? CABasicAnimation, let path = animation.keyPath, path.hasPrefix("position") || path.hasPrefix("bounds") else { continue }
                    if let motion = ChatInputDocumentMotion.of(animation, now: now) {
                        return motion
                    }
                }
            }
            current = v.superview
        }
        return nil
    }

    static func animatePosition(_ layer: CALayer, from start: NSRect, to end: NSRect, motion: ChatInputDocumentMotion) {
        guard motion.duration > 0 else { return }
        let position = layer.position
        let animation = CABasicAnimation(keyPath: "position")
        animation.fromValue = NSValue(point: NSPoint(x: position.x + start.minX - end.minX, y: position.y + start.minY - end.minY))
        animation.toValue = NSValue(point: position)
        animation.duration = motion.duration
        animation.timingFunction = ChatInputDocumentMotion.timing(motion.curve)
        layer.add(animation, forKey: "position")
    }

    static func dropStaleMoves(_ layer: CALayer) {
        if let move = layer.animation(forKey: "position") as? CABasicAnimation, !move.isAdditive,
           let to = (move.toValue as? NSValue)?.pointValue, to != layer.position {
            layer.removeAnimation(forKey: "position")
        }
        if let resize = layer.animation(forKey: "bounds") as? CABasicAnimation, !resize.isAdditive,
           let to = (resize.toValue as? NSValue)?.rectValue, to.size != layer.bounds.size {
            layer.removeAnimation(forKey: "bounds")
        }
        if let resize = layer.animation(forKey: "bounds.size.height") as? CABasicAnimation, !resize.isAdditive,
           let to = resize.toValue as? NSNumber, CGFloat(to.doubleValue) != layer.bounds.height {
            layer.removeAnimation(forKey: "bounds.size.height")
        }
    }

    private static var growthCount = 0

    static func followGrowth(_ layer: CALayer, from old: NSRect, to new: NSRect, flippedParent: Bool, motion: ChatInputDocumentMotion) {
        let delta = new.height - old.height
        guard motion.duration > 0, old.height > 0, old.minY == new.minY, abs(delta) > 0.25 else { return }
        let animation = CABasicAnimation(keyPath: "position")
        animation.fromValue = NSValue(point: NSPoint(x: 0, y: flippedParent ? delta : -delta))
        animation.toValue = NSValue(point: .zero)
        animation.isAdditive = true
        animation.duration = motion.duration
        animation.timingFunction = ChatInputDocumentMotion.timing(motion.curve)
        animation.isRemovedOnCompletion = true
        growthCount &+= 1
        layer.add(animation, forKey: "growth\(growthCount)")
    }
}

struct ChatInputDocumentPlacement: Equatable {
    var frame: NSRect
    var clip: NSRect? = nil
    var radius: CGFloat = 0
    var hidden: Bool = false
    var opacity: Double = 1
    var fade: ChatInputDocumentMotion? = nil
    var from: Double? = nil
    var start: NSRect? = nil
    var motion: ChatInputDocumentMotion? = nil
    var contentHeight: CGFloat? = nil
}

enum ChatInputDocumentLayout {
    static func recordingFrame(content: NSRect, height: CGFloat) -> NSRect {
        let edge = ChatInputView.inputSideInset
        return NSRect(x: content.minX + edge, y: content.minY, width: max(0, content.width - edge * 2), height: height)
    }

    static func container(_ rect: NSRect, height: CGFloat) -> NSRect {
        NSRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }

    static func field(_ rect: NSRect, in field: NSRect, height: CGFloat) -> NSRect {
        let origin = container(field, height: height).origin
        return rect.offsetBy(dx: origin.x, dy: origin.y)
    }

    static func attachButtons(_ attach: NSRect, height: CGFloat, expanded: Bool) -> (attach: NSRect, ai: NSRect) {
        let side = expanded ? max(0, attach.height - (ChatInputAttachMenu.expandedHeight - ChatInputAttachMenu.collapsedHeight)) : attach.height
        let button = container(NSRect(x: attach.minX, y: attach.minY, width: attach.width, height: side), height: height)
        let top = container(NSRect(x: attach.minX, y: attach.maxY - side, width: attach.width, height: side), height: height)
        return (button, top)
    }
}

struct ChatInputDocumentGlassSlot: Equatable {
    let id: String
    let frame: NSRect
    let radius: CGFloat
    let motion: ChatInputDocumentMotion
    let visible: Bool
    var tint: NSColor? = nil
    var usesDefaultTint = false
    var exitFade: Double? = nil

    var transition: String {
        if let exitFade { return "|fade/\(exitFade)" }
        return id == "glass.delete" ? "grow@0.85|" : "|"
    }

    static func slots(glass part: ChatInputDocumentPart?, placed: ChatInputDocumentPlacement?, extraSlots: [ChatInputDocumentGlassSlot]) -> [ChatInputDocumentGlassSlot] {
        var slots: [ChatInputDocumentGlassSlot] = []
        if let part, part.attached, let placed {
            let canvas = placed.frame
            let shown = !placed.hidden
            for (slot, id) in [("a", "glass.attach"), ("t", "glass.text"), ("v", "glass.voice"), ("b", "glass.botMenu"), ("k", "glass.keyboard")] {
                guard case let .record(member)? = part.state[slot] else { continue }
                let x = CGFloat(member["x"]?.asDouble ?? 0)
                let y = CGFloat(member["y"]?.asDouble ?? 0)
                let w = CGFloat(member["w"]?.asDouble ?? 0)
                let h = CGFloat(member["h"]?.asDouble ?? 0)
                let motion = ChatInputDocumentMotion(duration: member["d"]?.asDouble ?? 0, curve: member["c"]?.asString ?? "easeOut")
                slots.append(ChatInputDocumentGlassSlot(id: id, frame: NSRect(x: canvas.minX + x, y: canvas.minY + y, width: w, height: h), radius: 20, motion: motion, visible: member["on"] == .bool(true) && shown))
            }
        }
        slots.append(contentsOf: extraSlots)
        return slots
    }

}
