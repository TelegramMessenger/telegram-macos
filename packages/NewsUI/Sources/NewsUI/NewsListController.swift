import Cocoa
import TGUIKit
import TelegramTheme
import AvatarUI

final class NewsListView: View {
    private static let headerBottomInset: CGFloat = 10
    private static let edgeExtension: CGFloat = 20

    let tableView = TableView(frame: .zero)
    private let edgeView = EdgeEffectView(frame: .zero)
    private(set) var pillView: NewsNewPostsPillView?
    private var pillShown: Bool = false
    private weak var refreshOverlay: NewsRefreshDropView?
    private var edgeVisibility: CGFloat = 0

    var topInset: CGFloat = 0 {
        didSet {
            guard topInset != oldValue else {
                return
            }
            var insets = tableView.contentInsets
            insets.top = topInset
            tableView.contentInsets = insets
            tableView.scrollerInsets = NSEdgeInsets(top: NewsListView.edgeExtension, left: 0, bottom: 0, right: 0)
            tableView.clipView.scroll(to: NSMakePoint(0, -topInset))
            tableView.reflectScrolledClipView(tableView.clipView)
            updateEdgeVisibility()
            needsLayout = true
        }
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundColor = .clear
        tableView.getBackgroundColor = {
            .clear
        }
        tableView.documentSubviewKeptAboveRows = { $0 is NewsShimmerView || $0 is AvatarControl }
        addSubview(tableView)
        edgeView.isEventLess = true
        edgeView.layer?.opacity = 0
        addSubview(edgeView)
        tableView.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { [weak self] _ in
            self?.updateEdgeVisibility()
            if let self { NewsMorphListPass.updateAvatars(table: self.tableView, animated: false) }
        }))
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var jumpOverlay: NewsShimmerView?

    func slideForJump(cut: CGFloat, completion: @escaping () -> Void) {
        endJumpSlide()
        let height = frame.height
        let distance = max(0, height - cut)
        guard distance > 0, let tableLayer = tableView.layer else {
            completion()
            return
        }
        let overlay = NewsShimmerView(frame: NSMakeRect(0, topInset, frame.width, max(0, height - topInset)))
        overlay.update(size: overlay.frame.size)
        addSubview(overlay, positioned: .above, relativeTo: tableView)
        jumpOverlay = overlay
        tableLayer.animate(from: NSValue(point: .zero), to: NSValue(point: NSMakePoint(0, distance)), keyPath: "position", timingFunction: .spring, duration: 0.5, removeOnCompletion: false, additive: true, forKey: "newsJumpSlide")
        overlay.layer?.animate(from: NSValue(point: NSMakePoint(0, -distance)), to: NSValue(point: .zero), keyPath: "position", timingFunction: .spring, duration: 0.5, additive: true, completion: { [weak self, weak overlay] _ in
            guard let self = self, self.jumpOverlay === overlay, overlay != nil else {
                return
            }
            completion()
        }, forKey: "newsJumpSlide")
    }

    func endJumpSlide() {
        tableView.layer?.removeAnimation(forKey: "newsJumpSlide")
        jumpOverlay?.removeFromSuperview()
        jumpOverlay = nil
    }

    func installPill(action: @escaping () -> Void) {
        let pillView = NewsNewPostsPillView(frame: .zero)
        pillView.layer?.opacity = 0
        pillView.userInteractionEnabled = false
        pillView.set(handler: { _ in
            action()
        }, for: .Click)
        addSubview(pillView)
        self.pillView = pillView
    }

    func updatePill(title: String?, animated: Bool) {
        guard let pillView = pillView else {
            return
        }
        if let title = title {
            if pillView.title != title {
                pillView.update(title: title)
                layoutPill()
            }
            if !pillShown {
                pillShown = true
                updatePillVisibility(animated: animated)
            }
        } else if pillShown {
            pillShown = false
            updatePillVisibility(animated: animated)
        }
    }

    private func updatePillVisibility(animated: Bool) {
        let visible = pillShown && refreshOverlay == nil
        pillView?.userInteractionEnabled = visible
        pillView?.change(opacity: visible ? 1 : 0, animated: animated)
    }

    func setRefreshOverlay(_ view: NewsRefreshDropView?) {
        guard refreshOverlay !== view else { return }
        refreshOverlay?.removeFromSuperview()
        refreshOverlay = view
        if let view = view {
            view.updateLocalizationAndTheme(theme: theme)
            addSubview(view)
            layoutRefreshOverlay()
        }
        updatePillVisibility(animated: view == nil)
    }

    private func layoutRefreshOverlay() {
        refreshOverlay?.updateLayout(center: bounds.midX, top: topInset + NewsRefreshPresentation.topInset)
    }

    private func layoutPill() {
        guard let pillView = pillView else {
            return
        }
        let size = pillView.size
        pillView.frame = NSMakeRect(floorToScreenPixels(backingScaleFactor, (frame.width - size.width) / 2), topInset + 8, size.width, size.height)
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        layoutEdge()
    }

    private func layoutEdge() {
        guard topInset > 0 else {
            edgeView.isHidden = true
            return
        }
        let edgeFrame = NSMakeRect(0, 0, frame.width, topInset + NewsListView.edgeExtension)
        let fadeHeight = NewsListView.headerBottomInset + NewsListView.edgeExtension
        let blur: EdgeEffectView.Blur? = System.blurEnabled ? EdgeEffectView.Blur(rect: edgeFrame, edgeSize: fadeHeight) : nil
        edgeView.isHidden = false
        edgeView.frame = edgeFrame
        edgeView.update(color: theme.colors.background, blur: blur, alpha: 0.85, edge: .bottom, edgeSize: fadeHeight, rect: edgeFrame, transition: .immediate)
    }

    func merge(_ transition: TableUpdateTransition) {
        NewsMorphListPass.merge(table: tableView, transition: transition)
        if case .saveVisible(_, false) = transition.state {
            updateEdgeVisibility(immediately: true)
        }
    }

    private func updateEdgeVisibility(immediately: Bool = false) {
        let scrolled = tableView.documentOffset.y + topInset
        let visibility = min(1, max(0, scrolled / NewsListView.edgeExtension))
        guard immediately || visibility != edgeVisibility else {
            return
        }
        let animated = window != nil && abs(visibility - edgeVisibility) > 0.5
        edgeVisibility = visibility
        if immediately {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            edgeView.layer?.removeAnimation(forKey: "opacity")
            edgeView.layer?.opacity = Float(visibility)
            CATransaction.commit()
        } else {
            edgeView.change(opacity: visibility, animated: animated)
        }
    }

    override func layout() {
        super.layout()
        tableView.frame = bounds
        layoutEdge()
        layoutPill()
        layoutRefreshOverlay()
        updateEdgeVisibility()
    }
}

final class NewsListController: GenericViewController<NewsListView> {
    override init() {
        super.init()
        self.bar = .init(height: 0)
    }

    var tableView: TableView {
        return genericView.tableView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        readyOnce()
    }
}
