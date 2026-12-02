import Cocoa
import TGUIKit
import InputDataUI
import TelegramContext
import LoomCore

final class StorageUsageTabsView: View {
    private static let tabsID = "tabs"
    private static let controlHeight: CGFloat = 40

    private let scrollView = HorizontalScrollView(frame: .zero)
    private let document = View(frame: .zero)
    private let screen: LoomEmbeddedScreen
    private let select: (StorageUsageCollection) -> Void
    private var items: [StorageUsageCollection] = []
    private var selectedIndex: Int?
    private var laidOutFrames: [CGRect] = []
    private var needsSelectionReveal = false

    convenience init?(context: any AccountContextProtocol, select: @escaping (StorageUsageCollection) -> Void) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: "storage.tabs", bundle: .module), environment: environment, account: context, frame: CGRect(x: 0, y: 0, width: 1, height: Self.controlHeight)) else {
            return nil
        }
        self.init(screen: screen, select: select)
    }

    init(screen: LoomEmbeddedScreen, select: @escaping (StorageUsageCollection) -> Void) {
        self.screen = screen
        self.select = select
        super.init(frame: .zero)

        scrollView.hasHorizontalScroller = false
        scrollView.horizontalScrollElasticity = .automatic
        scrollView.backgroundColor = .clear
        scrollView.layer?.backgroundColor = NSColor.clear.cgColor
        document.layer?.masksToBounds = false
        document.addSubview(screen.view)
        scrollView.documentView = document
        addSubview(scrollView)
        screen.view.segmentAccessibilityParent = self
        screen.view.layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            screen.view.clipsToBounds = false
        }

        screen.view.onUpdate = { [weak self] _ in
            guard let self, self.screen.view.segmentFrames(id: Self.tabsID) != self.laidOutFrames else { return }
            self.needsSelectionReveal = true
            self.needsLayout = true
        }
        screen.view.onSegmentPick = { [weak self] element, index in
            guard element.style.id == Self.tabsID, let self, self.items.indices.contains(index) else { return }
            let item = self.items[index]
            self.reveal(index)
            self.select(item)
        }
    }

    required init(frame: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(items: [StorageUsageCollection], selected: StorageUsageCollection?) {
        let index = selected.flatMap { items.firstIndex(of: $0) }
        guard self.items != items || selectedIndex != index else { return }
        self.items = items
        selectedIndex = index
        screen.view.runtime.set("tabs", .list(items.map { .string($0.storageTabID) }))
        screen.view.runtime.set("selection", .int(index ?? -1))
        screen.view.updateNow()
        needsSelectionReveal = true
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    override func layout() {
        super.layout()
        laidOutFrames = screen.view.segmentFrames(id: Self.tabsID)
        let width = laidOutFrames.last?.maxX ?? 0
        scrollView.frame = bounds
        document.frame = CGRect(x: 0, y: 0, width: max(bounds.width, width + 16), height: bounds.height)
        let origin = max(8, floorToScreenPixels((bounds.width - width) / 2))
        let height = Self.controlHeight
        screen.view.isHidden = width == 0
        screen.view.frame = CGRect(x: origin, y: (bounds.height - height) / 2, width: max(1, width), height: height)
        if needsSelectionReveal, bounds.width > 0 {
            needsSelectionReveal = false
            if let selectedIndex {
                reveal(selectedIndex)
            }
        }
    }

    override func isAccessibilityElement() -> Bool { false }

    override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled else { return super.accessibilityChildren() }
        return screen.view.accessibilityChildren()
    }

    private func reveal(_ index: Int) {
        guard laidOutFrames.indices.contains(index) else { return }
        let target = screen.view.convert(laidOutFrames[index].insetBy(dx: -4, dy: 0), to: document)
        document.scrollToVisible(target)
    }
}

private extension StorageUsageCollection {
    var storageTabID: String {
        switch self {
        case .peers: return "peers"
        case .media: return "media"
        case .files: return "files"
        case .music: return "music"
        case .voice: return "voice"
        }
    }
}
