import Cocoa
import ComponentsUI
import CoreText
import LoomUI
import TGUIKit

final class ChatCompactTextFlight {
    let row = View()
    let bubble = ChatMessageBubbleBackdrop()
    let body: CALayer
    let baseline: NSPoint
    let stamp = View()
    private let content = View()
    private let scale: CGFloat
    private var replyView: ChatLoomDrawnReplyFlight?

    init?(item: ChatCompactTextItem, layout: ChatHistoryTextRowLayout, rowFrame: NSRect, historyFrame: NSRect) {
        let scale = item.presentation.scaleFactor
        guard let bodyText = layout.body, let firstBaseline = bodyText.hosted?.host.origins.first,
              let body = Self.textLayer(bodyText, scale: scale) else { return nil }
        self.scale = scale
        self.body = body
        self.baseline = CGPoint(x: bodyText.origin.x, y: bodyText.origin.y + firstBaseline.y)
        row.frame = rowFrame.size.bounds
        row.backgroundColor = .clear

        let bubbleFrame = layout.backdrop.frame
        bubble.frame = bubbleFrame
        bubble.setType(image: item.bubbleMask, border: nil, background: layout.backdrop.fill)
        bubble.setBackdropColor(item.presentation.chat.bubbleBackgroundColor(item.isIncoming, true))
        bubble.updateLayout(size: bubbleFrame.size, transition: .immediate)
        let gradient = item.chatInteraction.getGradientOffsetRect()
        let size = NSSize(width: gradient.width, height: gradient.height + 60)
        let inset = size.height - gradient.minY + rowFrame.height - bubbleFrame.maxY - 30
        bubble.update(rect: historyFrame.offsetBy(dx: bubbleFrame.minX, dy: inset), within: size, transition: .immediate)
        row.addSubview(bubble)
        content.frame = row.bounds
        content.backgroundColor = .clear
        row.addSubview(content)

        for box in layout.extras.boxes {
            let layer = CALayer()
            layer.frame = box.frame
            layer.backgroundColor = box.color.cgColor
            layer.cornerRadius = box.radius
            content.layer?.addSublayer(layer)
        }
        content.layer?.addSublayer(body)
        for part in layout.extras.parts {
            if let layer = Self.textLayer(part.text, scale: scale) {
                content.layer?.addSublayer(layer)
            }
        }
        if let frame = layout.extras.reactions, let reactions = item.reactionsLayout {
            let view = ChatReactionsView(frame: frame)
            view.update(with: reactions, animated: false)
            row.addSubview(view)
        }
        stamp.frame = layout.stamp
        stamp.backgroundColor = .clear
        row.addSubview(stamp)
        updateStamp(layout)
    }

    var showsText: Bool {
        guard body.superlayer === content.layer, body.contents != nil, let contentIndex = row.subviews.firstIndex(of: content),
              let bubbleIndex = row.subviews.firstIndex(of: bubble) else { return false }
        return contentIndex > bubbleIndex
    }

    func bindReply(_ item: ChatCompactTextItem, theme: LoomTheme) {
        guard item.compactReply != nil else {
            replyView?.view.removeFromSuperview()
            replyView = nil
            return
        }
        if let replyView {
            replyView.update(item)
        } else if let reply = ChatLoomDrawnReplyFlight(item: item, bounds: row.bounds, theme: theme) {
            replyView = reply
            row.addSubview(reply.view)
        }
    }

    func updateStamp(_ layout: ChatHistoryTextRowLayout) {
        stamp.frame = layout.stamp
        stamp.subviews.forEach { $0.removeFromSuperview() }
        stamp.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        for text in [layout.time, layout.edit].compactMap({ $0 }) {
            if let layer = Self.textLayer(text, scale: scale) {
                layer.frame = localStampFrame(layer.frame)
                stamp.layer?.addSublayer(layer)
            }
        }
        for mark in [layout.state, layout.read].compactMap({ $0 }) + layout.extras.marks {
            let layer = CALayer()
            layer.frame = localStampFrame(mark.frame)
            layer.contents = mark.image
            stamp.layer?.addSublayer(layer)
        }
        if let clock = layout.chrome.clock {
            let view = SendingClockProgress(frame: localStampFrame(clock.frame))
            view.set(frame: clock.face, hour: clock.hour, minute: clock.minute)
            stamp.addSubview(view)
        }
    }

    private func localStampFrame(_ frame: CGRect) -> CGRect {
        frame.offsetBy(dx: -stamp.frame.minX, dy: -stamp.frame.minY)
    }

    private static func textLayer(_ text: ChatLoomTextBubble.Text, scale: CGFloat) -> CALayer? {
        guard let host = text.hosted?.host,
              let image = generateImage(text.drawingSize, contextGenerator: { size, context in
                  context.clear(size.bounds)
                  context.translateBy(x: 0, y: size.height)
                  context.scaleBy(x: 1, y: -1)
                  for fill in host.backgroundFills {
                      context.setFillColor(fill.color)
                      context.fill(fill.rect)
                  }
                  context.setAllowsFontSmoothing(text.smooth)
                  context.setShouldSmoothFonts(text.smooth)
                  context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                  for (line, origin) in zip(host.lines, host.origins) {
                      context.textPosition = origin
                      CTLineDraw(line, context)
                  }
                  for fill in host.fills {
                      context.setFillColor(fill.color)
                      context.fill(fill.rect)
                  }
              }, scale: scale) else { return nil }
        let layer = CALayer()
        layer.contents = image
        layer.contentsScale = scale
        layer.frame = CGRect(origin: text.origin, size: text.drawingSize)
        return layer
    }
}
