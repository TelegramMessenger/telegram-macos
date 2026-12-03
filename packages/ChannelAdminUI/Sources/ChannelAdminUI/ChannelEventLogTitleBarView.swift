import AvatarUI
import Cocoa
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit

final class ChannelEventLogTitleBarView: TitledBarView {
    let searchView = SearchView(frame: .zero)
    var onQuery: ((String) -> Void)?
    var onCancel: (() -> Void)?
    var isSearching: Bool { searching }
    private let glassContainer = GlassContainerView(frame: .zero, spacing: 10)
    private let titleGlass = LiquidGlassView(frame: .zero, cornerRadius: 20, hasShadow: false, hasBorder: true)
    private let searchGlass = LiquidGlassView(frame: .zero, cornerRadius: 20, hasShadow: false, hasBorder: true)
    private let titleContent = View(frame: .zero)
    private let titleText = TextView()
    private let statusText = TextView()
    private let searchContent = View(frame: .zero)
    private let avatar = AvatarStoryControl(font: .avatar(12), size: NSMakeSize(32, 32))
    private var titleString = ""
    private var statusString = ""
    private var statusKey = ""
    private var localize: ((String) -> String)?
    private var searching = false
    private var searchTransitionId: UInt = 0

    override init(controller: ViewController, _ text: NSAttributedString? = nil, _ status: NSAttributedString? = nil, textInset: CGFloat? = nil) {
        super.init(controller: controller, text, status, textInset: 0)
        addSubview(glassContainer)
        glassContainer.addGhost(titleGlass)
        glassContainer.addGhost(searchGlass)
        addSubview(titleContent)
        containerView.isHidden = true
        titleContent.addSubview(titleText)
        titleContent.addSubview(statusText)
        titleText.isSelectable = false
        statusText.isSelectable = false
        titleText.isEventLess = true
        statusText.isEventLess = true
        titleContent.addSubview(avatar)
        titleContent.layer?.masksToBounds = true
        titleContent.layer?.cornerRadius = 20
        titleContent.isEventLess = true
        avatar.userInteractionEnabled = false
        addSubview(searchContent)
        searchContent.addSubview(searchView)
        searchContent.layer?.masksToBounds = true
        searchContent.layer?.cornerRadius = 20
        searchContent.isHidden = true
        searchGlass.isHidden = true
        searchContent.layer?.opacity = 0
        ContainedViewLayoutTransition.immediate.updateAlpha(view: searchGlass, alpha: 0)
        searchView.backgroundColor = .clear
        searchView.searchInteractions = SearchInteractions({ [weak self] state, _ in
            guard let self else { return }
            if state.state == .None, self.searching {
                self.onCancel?()
            }
        }, { [weak self] state in
            guard let self else { return }
            self.searchView.updateClearVisibility(!state.request.isEmpty)
            self.onQuery?(state.request)
        })
    }

    func setPeer(account: Account, peer: Peer) {
        avatar.setPeer(account: account, peer: peer, disableForum: true)
    }

    func set(title: String, statusKey: String, localize: @escaping (String) -> String) {
        titleString = title
        self.statusKey = statusKey
        self.localize = localize
        statusString = localize(statusKey)
        needsLayout = true
    }

    override func accessibilityLabel() -> String? {
        titleString
    }

    override func accessibilityValue() -> Any? {
        statusString
    }

    func setSearching(_ value: Bool) {
        guard searching != value else { return }
        layoutSubtreeIfNeeded()
        searching = value
        searchTransitionId &+= 1
        let transitionId = searchTransitionId
        searchContent.isHidden = false
        searchGlass.isHidden = false
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let transition: ContainedViewLayoutTransition = .animated(duration: reduceMotion ? 0.1 : 0.22, curve: .easeOut)
        updateLayout(size: bounds.size, transition: reduceMotion ? .immediate : transition)
        transition.updateAlpha(view: searchContent, alpha: value ? 1 : 0)
        transition.updateAlpha(view: searchGlass, alpha: value ? 1 : 0, completion: { [weak self] _ in
            guard let self, self.searchTransitionId == transitionId else { return }
            self.searchContent.isHidden = !value
            self.searchGlass.isHidden = !value
        })
        if value {
            layoutSubtreeIfNeeded()
            searchView.setString("")
            searchView.change(state: .Focus, false)
            searchView.updateClearVisibility(false)
        } else {
            searchView.setString("")
            searchView.change(state: .None, false)
        }
    }

    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        transition.updateFrame(view: glassContainer, frame: NSRect(origin: .zero, size: size))
        glassContainer.updateLayout(size: size, transition: transition)
        let left = (controller?.leftBarView?.frame.maxX ?? 52) + 10
        let right = (controller?.rightBarView?.frame.minX ?? size.width - 52) - 10
        let availableWidth = max(0, right - left)
        let titleAttributes = NSAttributedString.initialize(string: titleString, color: presentation.colors.text, font: .medium(14))
        let statusAttributes = NSAttributedString.initialize(string: statusString, color: presentation.colors.grayText, font: .normal(13))
        let preferredTitleWidth = max(titleAttributes.size().width, statusAttributes.size().width) + 62
        let compactTitleWidth = min(min(260, max(220, preferredTitleWidth)), max(40, availableWidth - 170))
        let y = (size.height - 40) / 2
        let titleRect = NSMakeRect(left, y, compactTitleWidth, 40)
        let expandedSearchRect = NSMakeRect(left + compactTitleWidth + 10, y, max(0, availableWidth - compactTitleWidth - 10), 40)
        let searchRect = searching ? expandedSearchRect : NSMakeRect(right - 40, y, 40, 40)
        glassContainer.setGhostFrame(titleGlass, frame: titleRect, transition: transition)
        glassContainer.setGhostFrame(searchGlass, frame: searchRect, transition: transition)
        transition.updateFrame(view: titleContent, frame: titleRect)
        transition.updateFrame(view: searchContent, frame: searchRect)
        avatar.frame = NSMakeRect(4, 4, 32, 32)
        let titleLayout = TextViewLayout(titleAttributes, maximumNumberOfLines: 1)
        let statusLayout = TextViewLayout(statusAttributes, maximumNumberOfLines: 1)
        titleLayout.measure(width: max(1, compactTitleWidth - 58))
        statusLayout.measure(width: max(1, compactTitleWidth - 58))
        titleText.update(titleLayout)
        statusText.update(statusLayout)
        let titleY = floor((40 - titleLayout.layoutSize.height - statusLayout.layoutSize.height - 2) / 2)
        titleText.setFrameOrigin(NSMakePoint(44, titleY))
        statusText.setFrameOrigin(NSMakePoint(44, titleY + titleLayout.layoutSize.height + 2))
        searchView.frame = NSRect(origin: .zero, size: expandedSearchRect.size)
    }

    override func layout() {
        super.layout()
        updateLayout(size: bounds.size, transition: .immediate)
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        searchView.updateLocalizationAndTheme(theme: theme)
        searchView.backgroundColor = .clear
        if let localize {
            statusString = localize(statusKey)
        }
        titleGlass.updateLocalizationAndTheme(theme: theme)
        searchGlass.updateLocalizationAndTheme(theme: theme)
        needsLayout = true
    }

    required init(frame frameRect: NSRect) { fatalError("init(frame:) has not been implemented") }
    required convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
