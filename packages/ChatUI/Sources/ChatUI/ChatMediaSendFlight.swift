import Cocoa
import HostedRows
import LoomCore
import LoomUI
import TGUIKit
import Postbox
import TelegramCore
import TelegramUtils

public struct ChatMediaSendFlightSource {
    public let rect: NSRect
    public let snapshot: CGImage?
    public let cornerRadius: CGFloat
    public let sourceLayer: CALayer?
    private let screenRect: NSRect?

    public init(rect: NSRect, snapshot: CGImage?, cornerRadius: CGFloat = 0, sourceLayer: CALayer? = nil, window: NSWindow? = nil) {
        self.rect = rect
        self.snapshot = snapshot
        self.cornerRadius = cornerRadius
        self.sourceLayer = sourceLayer
        self.screenRect = window?.convertToScreen(rect)
    }

    public init?(view: NSView, rect: NSRect, snapshot: CGImage? = nil, cornerRadius: CGFloat = 0, sourceLayer: CALayer? = nil) {
        guard let window = view.window, rect.width >= 1, rect.height >= 1 else {
            return nil
        }
        var snapshot = snapshot
        if snapshot == nil, let rep = view.bitmapImageRepForCachingDisplay(in: rect) {
            view.cacheDisplay(in: rect, to: rep)
            snapshot = rep.cgImage
        }
        self.init(rect: view.convert(rect, to: nil), snapshot: snapshot, cornerRadius: cornerRadius, sourceLayer: sourceLayer, window: window)
    }

    fileprivate func rect(in view: NSView) -> NSRect {
        let windowRect = screenRect.flatMap { view.window?.convertFromScreen($0) } ?? rect
        return view.convert(windowRect, from: nil)
    }
}

public final class ChatMediaSendFlight {
    private static let concealKey = "mediaSendFlight.conceal"

    private struct Pending {
        let id: Int
        let source: ChatMediaSendFlightSource
        let mediaId: MediaId?
        let knownStableIds: Set<AnyHashable>
        let parked: CALayer?
    }

    private struct Destination {
        let stableId: AnyHashable
        let element: Element
        let frame: NSRect
        let content: NSRect
        let layers: [CALayer]
        let visual: Bool
    }

    private final class Poster {
        let layer = CALayer()
        weak var image: CALayer?
        weak var element: Element?
        let asset: String?
        var fading = false

        init(image: CALayer?, element: Element? = nil, bitmap: CGImage) {
            self.image = image
            self.element = element
            self.asset = element?.style.image
            layer.contents = bitmap
            layer.contentsGravity = .resize
        }
    }

    private final class Flight {
        let overlay: View
        weak var root: LoomView?
        let destinations: [Destination]
        let target: NSRect
        let bitmap: CGImage?
        weak var source: CALayer?
        var posters: [ObjectIdentifier: Poster] = [:]
        var front: Poster?
        var landedAt: CFTimeInterval?

        init(overlay: View, root: LoomView, destinations: [Destination], target: NSRect, source: ChatMediaSendFlightSource) {
            self.overlay = overlay
            self.root = root
            self.destinations = destinations
            self.target = target
            self.bitmap = source.snapshot
            self.source = source.sourceLayer
        }

        func remove() {
            if landedAt == nil {
                root?.setPresentationHosts([])
            }
            source?.removeAnimation(forKey: ChatMediaSendFlight.concealKey)
            posters.values.forEach { $0.layer.removeFromSuperlayer() }
            front?.layer.removeFromSuperlayer()
            overlay.removeFromSuperview()
        }
    }

    private weak var view: ChatControllerView?
    private let canLaunch: () -> Bool
    private var host: View?
    private var pending: Pending?
    private var nextId: Int = 0
    private var flight: Flight?

    init(view: ChatControllerView, canLaunch: @escaping () -> Bool) {
        self.view = view
        self.canLaunch = canLaunch
    }

    deinit {
        self.flight?.remove()
        self.pending?.parked?.removeFromSuperlayer()
        self.host?.removeFromSuperview()
    }

    private var reduceMotion: Bool {
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || TelegramUtilsHooks.shared.isLite(.animations)
    }

    public func launch(_ source: ChatMediaSendFlightSource, mediaId: MediaId? = nil) {
        self.dropPending(animated: false)
        guard !self.reduceMotion, self.canLaunch(), let view = self.view, view.chatTheme?.bubbled == true, let window = view.window, view.history.documentOffset.y < 20, let contentView = window.contentView else {
            return
        }

        var knownStableIds = Set<AnyHashable>()
        view.history.enumerateItems(with: { item in
            if let row = item as? ChatHistoryMessageRow, Self.matches(row.messages, mediaId: mediaId) {
                knownStableIds.insert(item.stableId)
            }
            return true
        })

        let host: View
        if let current = self.host, current.superview === contentView {
            host = current
        } else {
            self.host?.removeFromSuperview()
            host = View(frame: contentView.bounds)
            host.isEventLess = true
            host.backgroundColor = .clear
            host.layer?.masksToBounds = false
            host.autoresizingMask = [.width, .height]
            self.host = host
        }
        contentView.addSubview(host)

        var parked: CALayer?
        if let snapshot = source.snapshot, let hostLayer = host.layer {
            let layer = CALayer()
            layer.contents = snapshot
            layer.contentsGravity = .resize
            layer.cornerRadius = source.cornerRadius
            layer.masksToBounds = source.cornerRadius > 0
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.frame = source.rect(in: host)
            hostLayer.addSublayer(layer)
            CATransaction.commit()
            parked = layer
        }

        self.nextId += 1
        let id = self.nextId
        self.pending = Pending(id: id, source: source, mediaId: mediaId, knownStableIds: knownStableIds, parked: parked)
        delay(ChatVoiceSendFlightMotion.handOverTimeout, closure: { [weak self] in
            if self?.pending?.id == id {
                self?.dropPending(animated: true)
            }
        })
    }

    private func dropPending(animated: Bool) {
        guard let pending = self.pending else {
            return
        }
        self.pending = nil
        if let parked = pending.parked {
            if animated {
                parked.opacity = 0
                parked.add(flightAnimation(keyPath: "opacity", from: 1.0 as NSNumber, to: 0.0 as NSNumber, duration: 0.15, timingFunction: CAMediaTimingFunction(name: .easeInEaseOut), additive: false, completion: { [weak self, weak parked] in
                    parked?.removeFromSuperlayer()
                    self?.releaseHostIfIdle()
                }), forKey: "mediaFlightAlpha")
            } else {
                parked.removeFromSuperlayer()
            }
        }
        self.releaseHostIfIdle()
    }

    private func releaseHostIfIdle() {
        guard self.pending == nil, self.flight == nil, let host = self.host else {
            return
        }
        if host.layer?.sublayers?.contains(where: { $0.animation(forKey: "mediaFlightAlpha") != nil }) == true {
            return
        }
        host.removeFromSuperview()
        self.host = nil
    }

    private static func matches(_ messages: [Message], mediaId: MediaId?) -> Bool {
        messages.contains { message in
            guard !message.flags.contains(.Incoming), !message.containsSecretMedia else { return false }
            if let mediaId {
                return message.media.contains { $0.id == mediaId }
            }
            return message.flags.contains(.Unsent) && message.media.contains {
                $0 is TelegramMediaFile || $0 is TelegramMediaImage || $0 is TelegramMediaPaidContent
            }
        }
    }

    private func destination(for item: HostedRowItem, list: ChatLoomHistoryList, root: LoomView) -> Destination? {
        guard let row = item as? ChatHistoryMessageRow, let key = list.drawnKey(for: item),
              let element = list.realizedRowElement(key: key), let rootLayer = root.layer,
              let target = ChatLoomHistoryRowMotion.drawnTarget(of: element, view: root, root: rootLayer, presented: false) else { return nil }
        var preventsCapture = element.style.preventsCapture || row.messages.contains { message in
            message.attributes.contains { $0 is MediaSpoilerMessageAttribute }
        }
        element.forEachDescendant {
            preventsCapture = preventsCapture || $0.style.preventsCapture || $0.style.image.hasPrefix(ChatLoomVisualStore.protectedImagePrefix)
        }
        guard !preventsCapture else { return nil }
        let frame = root.unprojectedFrame(of: element) ?? target.frame
        let bubble = row.drawnBubbleFrame(rowWidth: frame.width)
        let visual = row.visualLayout
        let content: NSRect
        if let visual {
            content = visual.geometry.media
        } else if row.hasBubble {
            content = bubble
        } else if let sticker = row as? ChatCompactStickerItem {
            content = sticker.chromeContent
        } else if let attachment = row as? ChatCompactAttachmentItem {
            content = attachment.contentFrame
        } else {
            content = bubble
        }
        let rect = content.offsetBy(dx: frame.minX + list.drawnOffset(key), dy: frame.minY)
        guard !rect.isEmpty, root.visibleRect.contains(rect) else { return nil }
        return Destination(stableId: item.stableId, element: element, frame: frame, content: rect,
                           layers: target.layers + target.natives, visual: visual != nil)
    }

    func historyDidScroll() {
        guard let flight else { return }
        guard let view, let list = view.loomHistoryList?.list, let root = flight.root,
              root.window != nil, root.window === view.window,
              flight.landedAt != nil || (flight.overlay.superview === host && root.window === host?.window),
              flight.destinations.allSatisfy({ previous in
                  guard let item = view.history.item(stableId: previous.stableId),
                        let current = destination(for: item, list: list, root: root) else { return false }
                  return current.element === previous.element && current.frame.integral == previous.frame.integral && current.content.integral == previous.content.integral
              }) else {
            finish(flight)
            return
        }
    }

    func cancel() {
        dropPending(animated: false)
        if let flight { finish(flight) }
        host?.removeFromSuperview()
        host = nil
    }

    private static func conceal(_ layer: CALayer) {
        let animation = flightAnimation(keyPath: "opacity", from: 0, to: 0, duration: 1,
                                        timingFunction: CAMediaTimingFunction(name: .linear), additive: false, removeOnCompletion: false)
        layer.add(animation, forKey: concealKey)
    }

    private static func hasVisiblePixels(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return true
        default:
            let size = 8
            let format = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            guard let sample = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format),
                  let data = sample.data else { return false }
            sample.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            let bytes = data.assumingMemoryBound(to: UInt8.self)
            return stride(from: 3, to: size * size * 4, by: 4).contains { bytes[$0] > 0 }
        }
    }

    func tableDidUpdate() {
        historyDidScroll()
        guard let pending, let view, let host, let list = view.loomHistoryList?.list, let root = list.drawnRoot,
              let window = view.window, root.window === window, host.window === window else { return }

        var destinations: [Destination] = []
        view.history.enumerateVisibleItems(with: { item in
            guard !pending.knownStableIds.contains(item.stableId), let row = item as? ChatHistoryMessageRow,
                  Self.matches(row.messages, mediaId: pending.mediaId),
                  let destination = destination(for: item, list: list, root: root) else { return true }
            destinations.append(destination)
            return pending.mediaId == nil
        })
        guard let first = destinations.first else { return }

        let target = destinations.dropFirst().reduce(first.content) { $0.union($1.content) }
        let targetRect = root.convert(target, to: host)
        let sourceRect = pending.parked?.frame ?? pending.source.rect(in: host)
        guard targetRect.width > 0, targetRect.height > 0, sourceRect.width > 0, sourceRect.height > 0 else { return }

        if let flight {
            finish(flight)
        }

        start(pending: pending, destinations: destinations, sourceRect: sourceRect, targetRect: targetRect, target: target, host: host, root: root)
    }

    private func start(pending: Pending, destinations: [Destination], sourceRect: NSRect, targetRect: NSRect, target: NSRect, host: View, root: LoomView) {
        let overlayView = View(frame: targetRect)
        overlayView.isEventLess = true
        overlayView.backgroundColor = .clear
        guard let overlay = overlayView.layer else { return }
        overlay.masksToBounds = false
        let ease = CAMediaTimingFunction(name: .easeInEaseOut)
        let flight = Flight(overlay: overlayView, root: root, destinations: destinations, target: target, source: pending.source)
        let offset = NSPoint(x: sourceRect.midX - targetRect.midX, y: sourceRect.midY - targetRect.midY)
        let scale = NSSize(width: sourceRect.width / targetRect.width, height: sourceRect.height / targetRect.height)
        let scaleTransform = CATransform3DMakeScale(scale.width, scale.height, 1)

        let spring = CASpringAnimation(keyPath: "position")
        spring.mass = 1
        spring.stiffness = ChatTextSendFlightMotion.verticalStiffness
        spring.damping = ChatTextSendFlightMotion.verticalDamping
        spring.fromValue = NSValue(point: NSPoint(x: 0, y: offset.y))
        spring.toValue = NSValue(point: .zero)
        spring.duration = spring.settlingDuration
        spring.fillMode = .both
        spring.isAdditive = true
        spring.delegate = CALayerAnimationDelegate(completion: { [weak self, weak flight] completed in
            guard let flight else { return }
            if completed {
                self?.land(flight)
            } else {
                self?.finish(flight)
            }
        })
        let duration = ChatTextSendFlightMotion.horizontalDuration

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.pending = nil
        self.flight = flight
        pending.parked?.removeFromSuperlayer()
        host.addSubview(overlayView)
        overlayView._anchorPoint = CGPoint(x: 0.5, y: 0.5)
        if let source = flight.source { Self.conceal(source) }
        let transfers = destinations.map { destination -> (element: Element, host: LoomPresentationHost) in
            let rowHost = LoomPresentationHost(frame: root.convert(destination.frame, to: overlayView))
            overlayView.addSubview(rowHost)
            for layer in destination.layers {
                layer.removeAnimation(forKey: ChatLoomHistoryRowMotion.positionKey)
                layer.removeAnimation(forKey: ChatLoomHistoryRowMotion.enterKey)
                layer.removeAnimation(forKey: ChatLoomHistoryRowMotion.boundsKey)
            }
            return (destination.element, rowHost)
        }
        root.setPresentationHosts(transfers)
        guard transfers.allSatisfy({ root.unprojectedFrame(of: $0.element) != nil }) else {
            CATransaction.commit()
            finish(flight)
            return
        }

        if let image = pending.source.snapshot, !destinations.contains(where: \.visual) {
            let poster = Poster(image: nil, bitmap: image)
            poster.layer.frame = overlay.bounds
            poster.layer.cornerRadius = pending.source.cornerRadius / max(scale.width, scale.height)
            poster.layer.masksToBounds = poster.layer.cornerRadius > 0
            poster.layer.zPosition = 1
            overlay.addSublayer(poster.layer)
            flight.front = poster
            fade(poster)
        }
        overlay.add(flightAnimation(keyPath: "transform", from: NSValue(caTransform3D: scaleTransform), to: NSValue(caTransform3D: CATransform3DIdentity),
                                    duration: duration, timingFunction: ease, additive: false), forKey: "mediaFlightScale")
        overlay.add(flightAnimation(keyPath: "position", from: NSValue(point: NSPoint(x: offset.x, y: 0)), to: NSValue(point: .zero),
                                    duration: duration, timingFunction: ease, additive: true), forKey: "mediaFlightX")
        spring.beginTime = overlay.convertTime(CACurrentMediaTime(), from: nil) + ChatTextSendFlightMotion.verticalDelay
        overlay.add(spring, forKey: "mediaFlightY")
        CATransaction.commit()
        watchArtwork(flight)
    }

    private func land(_ flight: Flight) {
        guard self.flight === flight else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        flight.landedAt = CACurrentMediaTime()
        flight.root?.setPresentationHosts([])
        flight.source?.removeAnimation(forKey: Self.concealKey)
        flight.overlay.removeFromSuperview()
        CATransaction.commit()
        releaseHostIfIdle()
        if !flight.destinations.contains(where: \.visual) || flight.bitmap == nil {
            finish(flight)
        }
    }

    private func watchArtwork(_ flight: Flight) {
        guard self.flight === flight, let bitmap = flight.bitmap, let root = flight.root,
              flight.destinations.contains(where: \.visual) else { return }
        historyDidScroll()
        guard self.flight === flight else { return }
        guard let visualStore = view?.loomHistoryList?.list.drawnRows?.visual else {
            finish(flight)
            return
        }
        let expired = flight.landedAt.map { CACurrentMediaTime() - $0 >= ChatVoiceSendFlightMotion.handOverTimeout } ?? false
        var waiting = false
        var current = Set<ObjectIdentifier>()
        for destination in flight.destinations where destination.visual {
            var sawImage = false
            destination.element.forEachDescendant { child in
                guard child.kind == .image, child.style.image.hasPrefix(ChatLoomVisualStore.prefix),
                      let image = child.renderObject as? CALayer, image.superlayer != nil else { return }
                sawImage = true
                let id = ObjectIdentifier(image)
                current.insert(id)
                let poster: Poster
                if let active = flight.posters[id], active.image === image, active.element === child,
                   active.asset == child.style.image, active.fading || active.layer.superlayer === image {
                    poster = active
                } else {
                    let frame = root.rect(of: child).intersection(flight.target)
                    guard !frame.isEmpty, let corners = visualStore.spec(child.style.image)?.arguments.corners else { return }
                    poster = Poster(image: image, element: child, bitmap: bitmap)
                    poster.layer.contentsRect = CGRect(x: (frame.minX - flight.target.minX) / flight.target.width,
                                                       y: (frame.minY - flight.target.minY) / flight.target.height,
                                                       width: frame.width / flight.target.width, height: frame.height / flight.target.height)
                    poster.layer.frame = image.bounds
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    let clip = LoomImageOptions(topLeft: corners.topLeft.corner, topRight: corners.topRight.corner,
                                                bottomLeft: corners.bottomLeft.corner, bottomRight: corners.bottomRight.corner)
                    let attached = root.attachImagePlaceholder(poster.layer, to: child, clip: clip)
                    CATransaction.commit()
                    guard attached else { return }
                    flight.posters[id] = poster
                }
                if !poster.fading {
                    if let contents = image.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID,
                       Self.hasVisiblePixels(contents as! CGImage) {
                        fade(poster)
                    } else if expired {
                        fade(poster)
                    }
                }
                waiting = waiting || !poster.fading || poster.layer.superlayer != nil
            }
            waiting = waiting || (!sawImage && !expired)
        }
        for key in Array(flight.posters.keys) where !current.contains(key) {
            flight.posters.removeValue(forKey: key)?.layer.removeFromSuperlayer()
        }
        if flight.landedAt != nil, !waiting {
            finish(flight)
            return
        }
        delay(0.05, closure: { [weak self, weak flight] in
            if let flight { self?.watchArtwork(flight) }
        })
    }

    private func fade(_ poster: Poster) {
        poster.fading = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        poster.layer.opacity = 0
        poster.layer.add(flightAnimation(keyPath: "opacity", from: 1, to: 0, duration: 0.1,
                                         timingFunction: CAMediaTimingFunction(name: .easeInEaseOut), additive: false,
                                         completion: { [weak poster] in poster?.layer.removeFromSuperlayer() }), forKey: "mediaFlightAlpha")
        CATransaction.commit()
    }

    private func finish(_ flight: Flight) {
        guard self.flight === flight else { return }
        self.flight = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        flight.remove()
        releaseHostIfIdle()
        CATransaction.commit()
    }
}
