import Cocoa
import TGUIKit

final class ChatLayerRowView: ChatLayerSceneView {
    private(set) var senderName: ChatLayerTextNode?
    private var senderBindingVersion: UInt64 = 0
    weak var layerHitBackground: NSView?

    private(set) var adminBadgeNode: ChatLayerControlNode?
    private var adminBadgeText: ChatLayerTextNode?
    private var adminBadgeTextMotion: MemberTagTextMotion?
    private var adminBadgeBackground: ChatLayerNode?

    func updateAdminBadge(_ layout: TextViewLayout?, origin: NSPoint, background: NSColor?, backgroundFrame: NSRect, interactive: Bool, animated: Bool, animateText: Bool = false, action: @escaping () -> Void) {
        guard let layout else {
            removeAdminBadgeBackground(animated: animated)
            if let node = adminBadgeNode {
                adminBadgeNode = nil
                adminBadgeText = nil
                adminBadgeTextMotion = nil
                removeAdminBadgeNode(node, animated: animated)
            }
            return
        }
        let size = layout.layoutSize
        let node: ChatLayerControlNode
        let text: ChatLayerTextNode
        if let current = adminBadgeNode, let currentText = adminBadgeText {
            node = current
            text = currentText
        } else {
            node = ChatLayerControlNode(id: "admin-badge")
            node.frame = NSRect(origin: origin, size: size)
            text = ChatLayerTextNode(id: "admin-badge-text")
            text.frame = NSRect(origin: .zero, size: size)
            do { try node.setChildren([text]) }
            catch { assertionFailure("Invalid admin badge tree") }
            adminBadgeNode = node
            adminBadgeText = text
            root.layer.zPosition = 1
            do { try root.setChildren(root.children + [node]) }
            catch { assertionFailure("Invalid admin badge tree") }
        }
        let previousText = text.textLayout?.attributedString.string
        let textChanged = animateText && previousText != layout.attributedString.string
        text.update(layout, knownHasFormattedDates: false)
        if text.frame.size != size {
            text.frame = NSRect(origin: .zero, size: size)
        }
        if textChanged || adminBadgeTextMotion != nil {
            let motion = adminBadgeTextMotion ?? MemberTagTextMotion()
            adminBadgeTextMotion = motion
            motion.update(layout, previousText: previousText, source: text.drawingLayer, animated: animateText)
        }
        if node.frame.size != size {
            node.frame = NSRect(origin: node.frame.origin, size: size)
        }
        node.removeAllHandlers()
        node.cursor = nil
        node.scaleOnClick = interactive
        node.userInteractionEnabled = interactive
        node.accessibilityRole = interactive ? .button : nil
        node.accessibilityLabel = interactive ? TGUIKitAccessibility.spokenText(layout.attributedString) : nil
        if interactive {
            node.set(handler: { _ in action() }, for: .Click)
        }
        if let background {
            let current: ChatLayerNode
            if let existing = adminBadgeBackground {
                current = existing
            } else {
                current = ChatLayerNode(id: "admin-badge-background")
                current.layer.masksToBounds = true
                current.layer.isOpaque = true
                if #available(macOS 10.15, *) { current.layer.cornerCurve = .continuous }
                adminBadgeBackground = current
                var children = root.children
                let index = children.firstIndex(where: { $0 === node }) ?? children.count
                children.insert(current, at: index)
                do { try root.setChildren(children) }
                catch { assertionFailure("Invalid admin badge tree") }
            }
            current.layer.backgroundColor = background.withAlphaComponent(0.2).cgColor
            if textChanged, previousText != nil {
                current.updateFrame(backgroundFrame, transition: .animated(duration: 0.2, curve: .easeOut))
            } else {
                current.frame = backgroundFrame
                if textChanged {
                    current.layer.animateAlpha(from: 0, to: 1, duration: 0.2, timingFunction: .easeInEaseOut)
                }
            }
            current.layer.cornerRadius = backgroundFrame.height / 2
        } else {
            removeAdminBadgeBackground(animated: animated)
        }
    }

    private func removeAdminBadgeBackground(animated: Bool) {
        guard let node = adminBadgeBackground else { return }
        adminBadgeBackground = nil
        removeAdminBadgeNode(node, animated: animated)
    }

    private func removeAdminBadgeNode(_ node: ChatLayerNode, animated: Bool) {
        (node as? ChatLayerControlNode)?.removeAllHandlers()
        do { try root.setChildren(root.children.filter { $0 !== node }) }
        catch { assertionFailure("Invalid admin badge tree") }
        if animated {
            root.layer.addSublayer(node.layer)
            let layer = node.layer
            let from = layer.presentation()?.opacity ?? layer.opacity
            layer.animateAlpha(from: CGFloat(from), to: 0, duration: 0.2, timingFunction: .easeOut, removeOnCompletion: false, completion: { [weak self, weak layer] _ in
                layer?.removeFromSuperlayer()
                self?.releaseEmptyLayerContent()
            })
            layer.animateScaleCenter(from: 1, to: 0.01, duration: 0.2, removeOnCompletion: false, timingFunction: .easeOut)
        } else {
            releaseEmptyLayerContent()
        }
    }

    func addChromeNode(_ node: ChatLayerNode) {
        root.layer.zPosition = 1
        do { try root.setChildren(root.children + [node]) }
        catch { assertionFailure("Invalid row chrome tree") }
    }

    func removeChromeNode(_ node: ChatLayerNode, animated: Bool) {
        removeAdminBadgeNode(node, animated: animated)
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect, deferred: true)
    }

    required convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitNode(at point: NSPoint) -> ChatLayerNode? {
        guard mayHitNode(at: point) else { return nil }
        guard let native = super.hitTest(convert(point, to: superview)) else { return nil }
        guard native === self || native === layerHitBackground else { return nil }
        return super.hitNode(at: point)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let native = super.hitTest(point)
        guard let native, hasLayerContent, native === self || native === layerHitBackground,
              super.hitNode(at: convert(point, from: superview)) != nil else { return native }
        return self
    }

    override func updatePointerCursor(_ cursor: NSCursor, at point: NSPoint?) {
        if let point, let native = super.hitTest(convert(point, to: superview)), native !== self, native !== layerHitBackground { return }
        super.updatePointerCursor(cursor, at: point)
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        if let window {
            let local = convert(window.convertPoint(fromScreen: point), from: nil)
            if let native = super.hitTest(convert(local, to: superview)), native !== self, native !== layerHitBackground {
                return native.accessibilityHitTest(point)
            }
        }
        return super.accessibilityHitTest(point)
    }

    func updateSenderName(_ layout: TextViewLayout?, toolTip: String?, frame: NSRect, animated: Bool) {
        senderBindingVersion &+= 1
        let version = senderBindingVersion
        guard let layout else {
            guard let previous = senderName else { return }
            previous.resetInteraction()
            guard senderBindingVersion == version else { return }
            senderName = nil
            do { try root.setChildren(root.children.filter { $0 !== previous }) }
            catch { assertionFailure("Invalid sender name tree") }
            if animated && window != nil && !visibleRect.isEmpty {
                root.layer.addSublayer(previous.layer)
                let layer = previous.layer
                layer.animateAlpha(from: CGFloat(layer.opacity), to: 0, duration: 0.2, timingFunction: .easeOut, removeOnCompletion: false, completion: { [weak self, weak layer] _ in
                    layer?.removeFromSuperlayer()
                    self?.releaseEmptyLayerContent()
                })
                layer.animateScaleCenter(from: 1, to: 0.01, duration: 0.2, removeOnCompletion: false, timingFunction: .easeOut)
            } else {
                releaseEmptyLayerContent()
            }
            return
        }
        let current: ChatLayerTextNode
        if let senderName {
            current = senderName
        } else {
            current = ChatLayerTextNode(id: "sender-name")
            current.frame = frame
            senderName = current
            root.layer.zPosition = 1
            do { try root.setChildren(root.children + [current]) }
            catch { assertionFailure("Invalid sender name tree") }
        }
        current.update(layout, knownHasFormattedDates: false)
        guard senderBindingVersion == version else { return }
        current.toolTip = toolTip
    }
}
