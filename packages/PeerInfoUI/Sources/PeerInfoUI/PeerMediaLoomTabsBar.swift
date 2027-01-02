import Foundation
import PlatformServices
import TelegramCore
import TelegramLinks
import TelegramTheme
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import PeerInfoRules

final class PeerMediaLoomTabsBar: LoomSectionsBarContent {
    static let source = LoomScreenSource.bundled(id: "peerinfo.media.tabs", bundle: .module)
    static let contentTabsInset: CGFloat = 12
    static let tabsHeight: CGFloat = 40
    static var contentCornerRadius: CGFloat { CGFloat(LoomSkinHost.tokens["profileCardRadius"] ?? 20) }
    private let showsTabs: Bool
    private let tabs: ValuePromise<Value>
    private let swipe = ValuePromise<Value>(.null)
    private let images: PeerMediaTabsImages
    private weak var host: LoomSectionsBar?
    private(set) var facts = peerMediaInitialTabs
    private(set) var titles: [String] = []
    var selectProfileTab: ((Int) -> Void)?
    var setMainTab: ((Int32) -> Void)?
    var positionChanged: (() -> Void)?
    var scrollPage: ((PlatformInputEvent) -> Bool)?
    var profileAppearance: PeerInfoCardAppearance? {
        didSet {
            facts["tint"] = profileAppearance.map { .string(String(PeerInfoLoomRowsItem.hex($0.fill).prefix(7))) } ?? .null
            publish()
        }
    }
    var directoryHeader: CGFloat?
    var searching = false
    let drawsOutsideBar: Bool
    private weak var sectionsContainer: (any LoomPageView)?
    private var appliedPosition: CGFloat?

    var attachedPageViews: [LoomHost] { sectionsContainer?.childHosts.filter { !$0.isHidden } ?? [] }

    var headerOverflow: CGFloat? {
        didSet {
            sectionsContainer?.layer?.cornerRadius = headerOverflow == nil ? Self.contentCornerRadius : 0
            if headerOverflow != oldValue { updateHeaderEdge() }
        }
    }

    var isHeaderPinned = false {
        didSet { if isHeaderPinned != oldValue { updateHeaderEdge() } }
    }

    func setAccountCounts(_ counts: Value) { facts["accountCounts"] = counts; publish() }
    var contentHeight: CGFloat? {
        if let directoryHeader { return directoryHeader + (searching ? Self.tabsHeight + 2 * Self.contentTabsInset : 0) }
        if facts["accountCounts"] != .null { return 100 }
        return showsTabs ? Self.contentTabsInset * 2 + Self.tabsHeight : 0
    }

    var searchBandStyle: LoomSearchBandStyle? {
        guard showsTabs else { return nil }
        let ink = profileAppearance?.mediaInk
        return LoomSearchBandStyle(background: profileAppearance?.fill, text: ink?.text, ink: ink?.accent)
    }

    init(account: Account? = nil, isProfileIntended: Bool) {
        showsTabs = account != nil
        drawsOutsideBar = isProfileIntended
        tabs = ValuePromise(.record(facts), ignoreRepeated: true)
        images = PeerMediaTabsImages(account: account)
    }

    func mount(in controller: LoomScreenController) -> LoomSectionsBar {
        let visible = showsTabs && directoryHeader == nil
        let libraries = LoomTelegramLibraries.sectionControls(
            tabs: { [tabs] in tabs.get().start(next: $0).dispose },
            position: { [swipe] in swipe.get().start(next: $0).dispose },
            select: { [weak self] index in
                guard let self else { return }
                if index < 0 { self.selectProfileTab?(index); return }
                self.appliedPosition = CGFloat(index)
                self.facts["selected"] = .int(index)
                (self.selectProfileTab ?? self.host?.select)?(index)
            },
            setMain: { [weak self] in self?.setMainTab?($0) }
        )
        let bar = controller.makeSectionsBar(source: visible ? Self.source : nil, libraries: libraries, images: images, content: self, height: facts["accountCounts"] == .null ? Self.contentTabsInset * 2 + Self.tabsHeight : 100)
        bar.view.isHidden = !visible
        host = bar
        return bar
    }

    func set(titles: [String], selected: Int) {
        self.titles = titles
        facts["titles"] = .list(titles.map(Value.string))
        set(selected: selected, animated: false)
    }

    func set(gifts: [PeerMediaTabsGift]) {
        images.files = Dictionary(gifts.map { ($0.file.fileId.id, $0.file) }, uniquingKeysWith: { first, _ in first })
        facts["gifts"] = .list(gifts.map { gift in
            .record(["id": .string(gift.id), "file": .string(String(gift.file.fileId.id))])
        })
        publish()
    }

    func set(tabs: [PeerMediaCollectionMode], own: Bool, canEdit: Bool) {
        facts["mainIds"] = .list(tabs.map { $0.profileTab == nil ? .null : .int(Int($0.rawValue)) })
        facts["giftTab"] = .int(drawsOutsideBar ? tabs.firstIndex(of: .gifts) ?? -1 : -1)
        facts["own"] = .bool(own)
        facts["canEdit"] = .bool(canEdit)
        publish()
    }

    func set(selected: Int, animated _: Bool) {
        facts["selected"] = .int(selected)
        appliedPosition = CGFloat(selected)
        swipe.set(.null)
        publish()
    }

    func set(position: CGFloat, animated: Bool) {
        if !animated || appliedPosition != position {
            appliedPosition = position
            swipe.set(.record(["value": .double(Double(position)), "animated": .bool(animated)]))
        }
        positionChanged?()
    }

    func set(label: String?) {
        facts["label"] = .string(label ?? "")
        publish()
    }

    private func publish() { tabs.set(.record(facts)) }

    func barScrollWheel(_ event: PlatformInputEvent) -> Bool { scrollPage?(event) == true }

    private func blockWidth(_ width: CGFloat) -> CGFloat { directoryHeader != nil ? width : drawsOutsideBar ? PeerInfoCardAppearance.cardWidth(for: width) : max(0, min(600, width - 40)) }

    func searchBandFrame(_ strip: NSRect) -> NSRect? {
        guard showsTabs else { return nil }
        let block = contentFrame(strip)
        return NSRect(x: block.minX, y: strip.minY + (directoryHeader ?? 0) + Self.contentTabsInset, width: block.width, height: Self.tabsHeight)
    }

    func contentFrame(_ frame: NSRect) -> NSRect {
        let width = blockWidth(frame.width)
        let top = headerOverflow.map { -$0 } ?? frame.minY
        return NSRect(x: frame.minX + floorToScreenPixels(host?.view.backingScaleFactor ?? System.backingScale, (frame.width - width) / 2), y: top, width: width, height: max(0, frame.maxY - top))
    }

    func attach(sections container: (any LoomPageView)?) {
        sectionsContainer = container
        guard let container else { return updateHeaderEdge() }
        container.hostHitTest = { [weak self] point, resolve in self?.isHeaderPinned == false && point.y < 0 ? nil : resolve() }
        container.backgroundToken = "clear"
        container.wantsLayer = true
        container.layer?.masksToBounds = true
        container.layer?.cornerRadius = directoryHeader == nil && headerOverflow == nil ? Self.contentCornerRadius : 0
        container.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        updateHeaderEdge()
    }

    private func updateHeaderEdge() {
        let frame = host?.view.frame ?? .zero
        var shown = Value.null
        if drawsOutsideBar, sectionsContainer != nil, let headerOverflow {
            let page = contentFrame(frame)
            shown = .record(["x": .double(page.minX - frame.minX), "width": .double(page.width), "tabsY": .double(frame.minY),
                             "overflow": .double(headerOverflow), "pinned": .bool(isHeaderPinned), "blur": .bool(Platform.current.glass.blurEnabled)])
        }
        guard facts["edge"] != shown else { return }
        facts["edge"] = shown
        publish()
    }

    func barDidLayout(_ frame: NSRect) {
        updateHeaderEdge()
        guard showsTabs else { return }
        let maxWidth = Value.double(Double(blockWidth(frame.width)))
        if facts["maxWidth"] != maxWidth {
            facts["maxWidth"] = maxWidth
            publish()
        }
    }
}
