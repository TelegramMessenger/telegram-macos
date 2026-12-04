import Cocoa
import TGUIKit
final class ChatSwipeToReplyView : View {

    static let controlSize = NSMakeSize(33, 33)

    private static let bleed: CGFloat = 22
    private static let progressLineWidth: CGFloat = 2
    private static let successRingRadius: CGFloat = 35
    private static let successFillLineWidth: CGFloat = 18

    private let contentLayer = SimpleLayer()
    private let semiFillLayer = SimpleShapeLayer()
    private let progressLayer = SimpleShapeLayer()
    private let fillLayer = SimpleShapeLayer()
    private let iconLayer = SimpleLayer()

    private var playedSuccessAnimation = false
    private var currentScale: CGFloat = 1

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        wantsLayer = true
        layer?.masksToBounds = false
        backgroundColor = .clear

        let bleed = ChatSwipeToReplyView.bleed
        let size = ChatSwipeToReplyView.controlSize
        let contentSize = NSMakeSize(size.width + bleed * 2, size.height + bleed * 2)
        let discRect = CGRect(origin: NSMakePoint(bleed, bleed), size: size)

        contentLayer.frame = CGRect(origin: NSMakePoint(-bleed, -bleed), size: contentSize)
        contentLayer.masksToBounds = false

        semiFillLayer.frame = discRect
        semiFillLayer.path = CGPath(ellipseIn: semiFillLayer.bounds, transform: nil)
        semiFillLayer.strokeColor = NSColor.clear.cgColor
        semiFillLayer.opacity = 0

        progressLayer.frame = CGRect(origin: NSMakePoint(bleed - 20, bleed - 20), size: NSMakeSize(size.width + 40, size.height + 40))
        progressLayer.fillColor = NSColor.clear.cgColor
        progressLayer.lineCap = .round
        progressLayer.lineWidth = ChatSwipeToReplyView.progressLineWidth

        fillLayer.frame = discRect
        fillLayer.fillColor = NSColor.clear.cgColor
        fillLayer.isHidden = true

        iconLayer.frame = discRect
        iconLayer.opacity = 0

        contentLayer.addSublayer(semiFillLayer)
        contentLayer.addSublayer(progressLayer)
        contentLayer.addSublayer(fillLayer)
        contentLayer.addSublayer(iconLayer)
        layer?.addSublayer(contentLayer)

        progressLayer.path = ringPath(progress: 0)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(fillColor: NSColor, icon: CGImage) {
        semiFillLayer.fillColor = fillColor.withAlphaComponent(0.6).cgColor
        progressLayer.strokeColor = fillColor.cgColor
        fillLayer.strokeColor = fillColor.cgColor

        let bleed = ChatSwipeToReplyView.bleed
        let size = ChatSwipeToReplyView.controlSize
        let iconSize = icon.backingSize

        iconLayer.contents = icon
        iconLayer.contentsScale = System.backingScale
        iconLayer.frame = CGRect(origin: NSMakePoint(bleed + (size.width - iconSize.width) / 2, bleed + (size.height - iconSize.height) / 2), size: iconSize)
    }

    func update(item: ChatRowItem) {
        if item.isBubbled, item.presentation.chatBackground != item.presentation.chatServiceItemColor {
            update(fillColor: item.presentation.chatServiceItemColor, icon: item.presentation.chat.chat_reply_swipe_bubble(theme: item.presentation))
        } else {
            update(fillColor: item.presentation.colors.grayBackground, icon: item.presentation.icons.chat_swipe_reply)
        }
    }

    func animateOut(completion: @escaping()->Void) {
        layer?.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false, completion: { _ in
            completion()
        })
        let from = currentScale
        currentScale = 0.2
        contentLayer.transform = CATransform3DMakeScale(0.2, 0.2, 1)
        contentLayer.animateScale(from: from, to: 0.2, duration: 0.3, timingFunction: .spring, removeOnCompletion: false)
    }

    private func ringPath(progress: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let center = NSMakePoint(progressLayer.bounds.midX, progressLayer.bounds.midY)
        path.addArc(center: center, radius: ChatSwipeToReplyView.controlSize.width / 2, startAngle: -.pi / 2, endAngle: -.pi / 2 + progress * 2 * .pi, clockwise: false)
        return path
    }

    func updateProgress(_ value: CGFloat) {
        let progress = max(0, min(1, value))

        var foregroundProgress = min(1, progress * 1.2)
        var scaleProgress = 0.65 + foregroundProgress * 0.35

        if !playedSuccessAnimation {
            progressLayer.path = ringPath(progress: progress)
        } else {
            foregroundProgress = progress
            scaleProgress = progress
            contentLayer.opacity = Float(progress)
        }

        semiFillLayer.opacity = Float(progress)

        currentScale = scaleProgress
        contentLayer.transform = CATransform3DMakeScale(scaleProgress, scaleProgress, 1)

        iconLayer.opacity = Float(foregroundProgress)
        iconLayer.transform = CATransform3DMakeScale(foregroundProgress, foregroundProgress, 1)

        if progress == 1 {
            playSuccessAnimation()
        }
    }

    private func playSuccessAnimation() {
        guard !playedSuccessAnimation else {
            return
        }
        playedSuccessAnimation = true

        currentScale = 1.1
        contentLayer.transform = CATransform3DMakeScale(1.1, 1.1, 1)
        contentLayer.animateScale(from: 1.0, to: 1.1, duration: 0.2, completion: { [weak self] _ in
            guard let self else { return }
            self.currentScale = 1
            self.contentLayer.transform = CATransform3DIdentity
            self.contentLayer.animateScale(from: 1.1, to: 1.0, duration: 0.15)
        })

        let progressLineWidth = progressLayer.lineWidth
        progressLayer.lineWidth = 0
        progressLayer.animate(from: NSNumber(value: Double(progressLineWidth)), to: NSNumber(value: 0.0), keyPath: "lineWidth", timingFunction: .linear, duration: 0.3)

        if let currentRing = progressLayer.path {
            let expandedRing = CGMutablePath()
            expandedRing.addArc(center: NSMakePoint(progressLayer.bounds.midX, progressLayer.bounds.midY), radius: ChatSwipeToReplyView.successRingRadius, startAngle: -.pi / 2, endAngle: -.pi / 2 + 2 * .pi, clockwise: false)
            progressLayer.path = expandedRing
            progressLayer.animate(from: currentRing, to: expandedRing, keyPath: "path", timingFunction: .spring, duration: 0.3)
        }
        progressLayer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3)
        progressLayer.opacity = 0

        fillLayer.isHidden = false
        let outerFill = CGPath(ellipseIn: fillLayer.bounds, transform: nil)
        fillLayer.path = outerFill
        fillLayer.lineWidth = ChatSwipeToReplyView.successFillLineWidth
        fillLayer.animate(from: NSNumber(value: Double(ChatSwipeToReplyView.progressLineWidth)), to: NSNumber(value: Double(ChatSwipeToReplyView.successFillLineWidth)), keyPath: "lineWidth", timingFunction: .linear, duration: 0.3)

        let innerFill = CGPath(ellipseIn: fillLayer.bounds.insetBy(dx: 9, dy: 9), transform: nil)
        fillLayer.path = innerFill
        fillLayer.animate(from: outerFill, to: innerFill, keyPath: "path", timingFunction: .linear, duration: 0.3)
    }
}

final class NativeRow: RowEnvironment {
    private var swipingRightView: View = View()

    private var playedSwipeToReplyHaptic: Bool = false

    var additionalRevealDelta: CGFloat {
        return 0
    }
    
    var containerX: CGFloat {
        return rowView.frame.minX
    }
    var width: CGFloat {
        return rowView.frame.width
    }
    
    static let revealActionInset: CGFloat = 4
    static let replyRevealThreshold: CGFloat = 100

    var rightRevealWidth: CGFloat {
        return 40
    }
    
    var leftRevealWidth: CGFloat {
        return 0
    }
    
    var endRevealState: SwipeDirection?
    
    func initRevealState() {
        defer {
            updateSwipingRightViewAttachment()
        }
        swipingRightView.removeAllSubviews()
        swipingRightView.setFrameSize(rightRevealWidth, frame.height)
        swipingRightView.layer?.masksToBounds = false

        guard let item = item as? ChatRowItem else {return}

        self.swipeDelta = 0
        self.playedSwipeToReplyHaptic = false

        let control = ChatSwipeToReplyView(frame: CGRect(origin: .zero, size: ChatSwipeToReplyView.controlSize))
        control.update(item: item)
        control.updateProgress(0)

        swipingRightView.addSubview(control)

        control.centerY(x: NativeRow.revealActionInset)
    }
    
    private var swipeDelta: CGFloat? = nil

    private func updateSwipingRightViewAttachment() {
        if swipingRightView.subviews.isEmpty {
            swipingRightView.removeFromSuperview()
        } else if swipingRightView.superview == nil {
            super.addSubview(swipingRightView)
        }
    }
    
    var hasRevealState: Bool {
        return !swipingRightView.subviews.isEmpty
    }
    
    func moveReveal(delta: CGFloat) {
        if swipingRightView.subviews.isEmpty {
            initRevealState()
        }
        
        
        let delta = delta - additionalRevealDelta
        
        self.swipeDelta = delta
        
        rowView.setFrameOrigin(NSMakePoint(delta, rowView.frame.minY))
        
        swipingRightView.change(pos: NSMakePoint(frame.width + delta, swipingRightView.frame.minY), animated: false)
        swipingRightView.change(size: NSMakeSize(max(rightRevealWidth, -delta), swipingRightView.frame.height), animated: false)

        
        
        guard let control = swipingRightView.subviews.first as? ChatSwipeToReplyView else {
            return
        }

        control.centerY(x: NativeRow.revealActionInset)

        let progress = min(1, max(0, -delta / NativeRow.replyRevealThreshold))
        control.updateProgress(progress)

        if progress == 1 {
            if !playedSwipeToReplyHaptic {
                playedSwipeToReplyHaptic = true
                recordHaptic()
            }
        } else {
            playedSwipeToReplyHaptic = false
        }
    }
    
    func completeReveal(direction: SwipeDirection) {

        let delta = self.swipeDelta ?? 0
        self.swipeDelta = nil
        self.playedSwipeToReplyHaptic = false

        if swipingRightView.subviews.isEmpty {
            initRevealState()
        }


        let updateRightSubviews:(Bool) -> Void = { [weak self] animated in
            guard let `self` = self else {return}
            guard animated, let control = self.swipingRightView.subviews.first as? ChatSwipeToReplyView else {
                self.swipingRightView.removeAllSubviews()
                self.updateSwipingRightViewAttachment()
                return
            }
            control.animateOut(completion: { [weak self] in
                self?.swipingRightView.removeAllSubviews()
                self?.updateSwipingRightViewAttachment()
            })
        }

        let failed:(@escaping(Bool)->Void)->Void = { [weak self] completion in
            guard let `self` = self else {return}
            self.rowView.change(pos: NSMakePoint(0, self.rowView.frame.minY), animated: true)
            self.swipingRightView.change(pos: NSMakePoint(self.frame.width, self.swipingRightView.frame.minY), animated: true, completion: completion)
            updateRightSubviews(true)
            self.endRevealState = nil
        }
        
        
        
        
        switch direction {
        case .left:
            failed({_ in})
        case .right:
            let invokeRightAction = -delta >= NativeRow.replyRevealThreshold
            if invokeRightAction {
                _ = (item as? ChatRowItem)?.replyAction()
            }
            failed({ completed in })
        default:
            self.endRevealState = nil
            failed({_ in})
        }
        
    }
    
    

func layoutSwipe(_ transition: ContainedViewLayoutTransition = .immediate) {
        if let delta = swipeDelta {
            transition.updateFrame(view: self.swipingRightView, frame: NSMakeRect(frame.width + delta, 0, max(rightRevealWidth, -delta), frame.height))
        } else {
            transition.updateFrame(view: self.swipingRightView, frame: NSMakeRect(frame.width, 0, rightRevealWidth, frame.height))
        }

}
var swipeContainer: View? { swipingRightView }
}
final class CandidateRow: RowEnvironment {
    private var swipingRightView: View?
    private var playedSwipeToReplyHaptic: Bool = false
    private var swipeDelta: CGFloat?

    var additionalRevealDelta: CGFloat { 0 }
    var containerX: CGFloat { rowView.frame.minX }
    var width: CGFloat { rowView.frame.width }
    static let revealActionInset: CGFloat = 4
    static let replyRevealThreshold: CGFloat = 100
    var rightRevealWidth: CGFloat { 40 }
    var leftRevealWidth: CGFloat { 0 }
    var endRevealState: SwipeDirection?

    private func updateSwipeLayout(_ transition: ContainedViewLayoutTransition) {
        guard let swipingRightView else { return }
        let delta = swipeDelta ?? 0
        transition.updateFrame(view: swipingRightView, frame: NSMakeRect(frame.width + delta, 0, max(rightRevealWidth, -delta), frame.height))
    }

    func initRevealState() {
        let previous = swipingRightView
        swipingRightView = nil
        swipeDelta = nil
        playedSwipeToReplyHaptic = false
        rowView.layer?.removeAnimation(forKey: "position")
        rowView.setFrameOrigin(NSMakePoint(0, rowView.frame.minY))
        previous?.removeFromSuperview()
        previous?.removeAllSubviews()

        guard let item = item as? ChatRowItem else { return }
        let container = View(frame: NSMakeRect(frame.width, 0, rightRevealWidth, frame.height))
        container.layer?.masksToBounds = false
        swipingRightView = container
        swipeDelta = 0

        let control = ChatSwipeToReplyView(frame: CGRect(origin: .zero, size: ChatSwipeToReplyView.controlSize))
        control.update(item: item)
        control.updateProgress(0)
        container.addSubview(control)
        control.centerY(x: CandidateRow.revealActionInset)
        super.addSubview(container)
    }

    var hasRevealState: Bool {
        return swipingRightView?.subviews.isEmpty == false
    }

    func moveReveal(delta: CGFloat) {
        if swipeDelta == nil || !hasRevealState {
            initRevealState()
        }
        guard let swipingRightView, let control = swipingRightView.subviews.first as? ChatSwipeToReplyView else { return }

        let delta = delta - additionalRevealDelta
        self.swipeDelta = delta
        rowView.setFrameOrigin(NSMakePoint(delta, rowView.frame.minY))
        swipingRightView.change(pos: NSMakePoint(frame.width + delta, swipingRightView.frame.minY), animated: false)
        swipingRightView.change(size: NSMakeSize(max(rightRevealWidth, -delta), swipingRightView.frame.height), animated: false)
        control.centerY(x: CandidateRow.revealActionInset)

        let progress = min(1, max(0, -delta / CandidateRow.replyRevealThreshold))
        control.updateProgress(progress)
        if progress == 1 {
            if !playedSwipeToReplyHaptic {
                playedSwipeToReplyHaptic = true
                recordHaptic()
            }
        } else {
            playedSwipeToReplyHaptic = false
        }
    }

    func completeReveal(direction: SwipeDirection) {
        guard let delta = swipeDelta, let container = swipingRightView,
              let control = container.subviews.first as? ChatSwipeToReplyView else { return }
        swipeDelta = nil
        playedSwipeToReplyHaptic = false
        endRevealState = nil

        if case .right = direction, -delta >= CandidateRow.replyRevealThreshold {
            _ = (item as? ChatRowItem)?.replyAction()
        }
        guard swipingRightView === container, container.subviews.first === control, swipeDelta == nil else { return }

        rowView.change(pos: NSMakePoint(0, rowView.frame.minY), animated: true)
        container.change(pos: NSMakePoint(frame.width, container.frame.minY), animated: true)
        control.animateOut(completion: { [weak self, weak container, weak control] in
            guard let self, let container, let control, self.swipingRightView === container,
                  container.subviews.first === control else { return }
            self.swipingRightView = nil
            container.removeFromSuperview()
            container.removeAllSubviews()
        })
    }


func layoutSwipe(_ transition: ContainedViewLayoutTransition = .immediate) {
updateSwipeLayout(transition)
}
var swipeContainer: View? { swipingRightView }
}
