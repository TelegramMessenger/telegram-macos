import AppKit
import TGUIKit

typealias WindowListCreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

func registerPlaceholderImages() {
    for name in ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand", "Icon_CopyCode", "Icon_NavigationBack", "Icon_MessageFile"] {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor.black.setFill()
            rect.insetBy(dx: 4, dy: 4).fill()
            return true
        }
        _ = image.setName(name)
    }
}

let palette: [String: (NSColor, (Bool, Bool, Bool))] = [
    "red": (NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), (true, false, false)),
    "green": (NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1), (false, true, false)),
    "blue": (NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1), (false, false, true)),
    "yellow": (NSColor(srgbRed: 1, green: 1, blue: 0, alpha: 1), (true, true, false)),
    "cyan": (NSColor(srgbRed: 0, green: 1, blue: 1, alpha: 1), (false, true, true)),
    "magenta": (NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1), (true, false, true)),
    "white": (NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), (true, true, true)),
]

final class HeightBox {
    var value: CGFloat
    init(_ value: CGFloat) {
        self.value = value
    }
}

final class SpaceBox {
    var space: CGFloat = 0
    var base: CGFloat = 60
}

class LabRowItem: TableRowItem {
    let id: String
    let colorName: String?
    let outgoing: Bool
    let order: Int
    let box: HeightBox
    let widget: Bool

    init(_ initialSize: NSSize, id: String, colorName: String?, outgoing: Bool, order: Int, height: CGFloat, widget: Bool = false) {
        self.id = id
        self.colorName = colorName
        self.outgoing = outgoing
        self.order = order
        self.box = HeightBox(height)
        self.widget = widget
        super.init(initialSize)
    }

    var color: NSColor {
        if let colorName, let entry = palette[colorName] {
            return entry.0
        }
        return outgoing ? NSColor(white: 0.40, alpha: 1) : NSColor(white: 0.22, alpha: 1)
    }

    override var stableId: AnyHashable { id }
    override var height: CGFloat { box.value }
    override func viewClass() -> AnyClass { widget ? LabWidgetRowView.self : LabRowView.self }

    override func resizeAnchor(previous: TableRowItem) -> TableRowResizeAnchor? {
        guard widget, let table = previous.table, abs(previous.height - height) > 0.5 else {
            return nil
        }
        if table.documentOffset.y <= 0.5 {
            return .bottom(oldHeight: previous.height, newHeight: height)
        }
        return .top
    }
}

final class LabSpacerItem: TableRowItem {
    let box: SpaceBox

    init(_ initialSize: NSSize, box: SpaceBox) {
        self.box = box
        super.init(initialSize)
    }

    override var stableId: AnyHashable { "bottom" }
    override var height: CGFloat { box.base + box.space }
    override func viewClass() -> AnyClass { LabSpacerView.self }
}

final class LabSpacerView: TableRowView {
    override var backdorColor: NSColor { .clear }
}

class LabRowView: TableRowView {
    let bubble = View()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(bubble)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor { .clear }

    func bubbleFrame(_ size: NSSize) -> NSRect {
        return NSMakeRect(40, 3, max(1, size.width - 80), max(1, size.height - 6))
    }

    override func set(item: TableRowItem, animated: Bool) {
        let previous = self.item?.height
        super.set(item: item, animated: animated)
        bubble.backgroundColor = (item as? LabRowItem)?.color ?? .clear
        if !animated, let previous, abs(previous - item.height) > 0.5, bubble.superview === self {
            bubble.layer?.removeAllAnimations()
        }
    }

    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        if bubble.superview === self {
            transition.updateFrame(view: bubble, frame: bubbleFrame(size))
        }
    }

    override func layout() {
        super.layout()
        if bubble.superview === self, bubble.layer?.animationKeys()?.isEmpty ?? true {
            bubble.frame = bubbleFrame(frame.size)
        }
    }
}

final class LabWidgetRowView: LabRowView {}

struct Violation {
    let time: Double
    let text: String
}

final class Flight {
    let id: String
    let container: View
    let bubble: View
    weak var rowView: LabRowView?
    var finished = false
    let start = CACurrentMediaTime()
    var origin: CGFloat = 0

    init(id: String, container: View, bubble: View, rowView: LabRowView) {
        self.id = id
        self.container = container
        self.bubble = bubble
        self.rowView = rowView
    }
}

struct Sample {
    let time: Double
    let tops: [String: CGFloat]
    let bottoms: [String: CGFloat]
    let flying: Set<String>
}

final class Lab {
    let name: String
    let window: Window
    let content: View
    let table: TableView
    let box = SpaceBox()
    var reading: ChatReadingSpace!
    var known: Set<AnyHashable>?
    var pendingFlight: String?
    var flights: [Flight] = []
    let started = CACurrentMediaTime()
    var samples: [Sample] = []
    var events: [(Double, String)] = []
    var violations: [Violation] = []
    var maxContinuity: CGFloat = 0
    var maxDrift: CGFloat = 0
    var foreign: Set<String> = []
    var performs = 0
    let capture: WindowListCreateImage?
    let tracked: Set<String>
    var nextOrder = 1000

    init(name: String, tracked: Set<String>) {
        self.name = name
        self.tracked = tracked
        let rect = NSMakeRect(0, 0, 420, 640)
        window = Window(contentRect: rect, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "ReadingSpaceLab"
        content = View(frame: rect)
        content.backgroundColor = .black
        window.contentView = content
        table = TableView(frame: rect, isFlipped: false)
        table.getBackgroundColor = { .black }
        content.addSubview(table)
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") {
            capture = unsafeBitCast(symbol, to: WindowListCreateImage.self)
        } else {
            capture = nil
        }
        window.setFrameOrigin(NSMakePoint(-6000, -6000))
        window.orderFrontRegardless()
    }

    var now: Double { CACurrentMediaTime() - started }

    func log(_ text: String) {
        events.append((now, text))
    }

    func violate(_ text: String) {
        violations.append(Violation(time: now, text: text))
    }

    func item(_ id: String, color: String?, outgoing: Bool, height: CGFloat, widget: Bool = false, order: Int? = nil) -> LabRowItem {
        let order = order ?? { nextOrder += 1; return nextOrder }()
        return LabRowItem(table.frame.size, id: id, colorName: color, outgoing: outgoing, order: order, height: height, widget: widget)
    }

    func populate(history: Int) {
        let box = self.box
        reading = ChatReadingSpace(table: table, spacerId: AnyHashable("bottom"), base: { box.base }, apply: { value in
            box.space = value
        })
        reading.onSettle = { [unowned self] in
            self.syncFlights()
        }
        table.instantRowGeometry = true
        table.changeCoordinator = { [unowned self] change in
            let time = CACurrentMediaTime()
            self.audited(at: time) {
                self.reading.perform(at: time, change)
            }
        }
        var items: [TableRowItem] = [LabSpacerItem(table.frame.size, box: box)]
        var messages: [LabRowItem] = []
        for index in 0 ..< history {
            messages.append(item("old\(index)", color: nil, outgoing: index % 2 == 0, height: index % 2 == 0 ? 56 : 80, order: index))
        }
        items.append(contentsOf: messages.reversed())
        table.insert(items: items, at: 0)
        known = Set(messages.filter(\.outgoing).map(\.stableId))
    }

    var messages: [LabRowItem] {
        var result: [LabRowItem] = []
        table.enumerateItems(with: { item in
            if let item = item as? LabRowItem {
                result.append(item)
            }
            return true
        })
        return result
    }

    func modelTop(_ id: AnyHashable) -> CGFloat? {
        guard let documentView = table.documentView, let item = table.item(stableId: id), let index = table.index(of: item) else {
            return nil
        }
        return table.convert(table.rectOf(index: index), from: documentView).minY
    }

    func visualTops(at time: CFTimeInterval) -> [AnyHashable: (top: CGFloat, height: CGFloat)] {
        var result: [AnyHashable: (top: CGFloat, height: CGFloat)] = [:]
        let range = table.visibleRows(2000)
        guard range.location != NSNotFound else {
            return result
        }
        for index in range.location ..< range.location + range.length where index < table.count {
            let item = table.item(at: index)
            guard item.stableId != AnyHashable("bottom"), let top = modelTop(item.stableId) else {
                continue
            }
            if flights.contains(where: { !$0.finished && AnyHashable($0.id) == item.stableId }) {
                continue
            }
            result[item.stableId] = (top + reading.offset(for: item.stableId, at: time), table.rectOf(index: index).height)
        }
        return result
    }

    func audited(at time: CFTimeInterval, _ body: () -> Void) {
        if reading.isPerforming {
            body()
            return
        }
        performs += 1
        reading.synchronize()
        let before = visualTops(at: time)
        let viewport = table.frame.height
        body()
        let after = visualTops(at: time)
        for (id, old) in before {
            guard let new = after[id] else {
                continue
            }
            let top = old.top, next = new.top + -(reading.lastJumps[id] ?? 0)
            guard (top + old.height > 0 && top < viewport) || (next + new.height > 0 && next < viewport) else {
                continue
            }
            let jump = abs(next - top)
            if snapping {
                continue
            }
            maxContinuity = max(maxContinuity, jump)
            if jump >= 0.5 {
                violate("discontinuity \(id) by \(String(format: "%.2f", next - top))pt")
                if verbose {
                    let rows = before.sorted { $0.value.top < $1.value.top }.map { "\($0.key)=\(Int($0.value.top))->\(Int(after[$0.key]?.top ?? -9999))" }
                    log("tops " + rows.joined(separator: " "))
                }
            }
        }
        auditKeys()
    }

    func auditKeys() {
        if let keys = table.documentView?.layer?.animationKeys() {
            for key in keys where key != ChatReadingSpace.glideKey && key != "tablePresentationRowsLease" {
                foreign.insert("document:\(key)")
            }
        }
        let range = table.visibleRows(2000)
        guard range.location != NSNotFound else {
            return
        }
        for index in range.location ..< range.location + range.length where index < table.count {
            guard let layer = table.item(at: index).view?.layer else {
                continue
            }
            for key in layer.animationKeys() ?? [] where key != ChatReadingSpace.rowGlideKey && !key.hasPrefix(ChatReadingSpace.rowContentKey) && !key.lowercased().contains("opacity") && !key.lowercased().contains("alpha") {
                foreign.insert("row:\(key)")
            }
        }
    }

    func controllerMerge(deleted: [Int] = [], inserted: [(Int, TableRowItem)] = [], updated: [(Int, TableRowItem)] = []) {
        if !deleted.isEmpty || !inserted.isEmpty {
            structuralChanges.append(now)
        }
        for (index, item) in updated {
            if let old = table.optionalItem(at: index) as? LabRowItem, let new = item as? LabRowItem, old.widget != new.widget {
                classChanges[new.stableId] = now
            }
        }
        let transition = TableUpdateTransition(deleted: deleted, inserted: inserted, updated: updated, animated: true, state: .none(nil))
        let time = CACurrentMediaTime()
        audited(at: time) {
            reading.perform(at: time) {
                table.merge(with: transition)
                updateAnchor()
            }
        }
        startPendingFlight()
    }

    func updateAnchor() {
        var outgoing = Set<AnyHashable>()
        var newest: LabRowItem?
        for message in messages {
            if message.outgoing {
                outgoing.insert(message.stableId)
            }
            if newest == nil || message.order > newest!.order {
                newest = message
            }
        }
        let previous = known
        known = outgoing
        if let previous, let newest, newest.outgoing, !previous.contains(newest.stableId) {
            if pendingFlight != nil {
                reading.delayNextGlide(0.07)
            }
            reading.begin(anchor: newest.stableId)
        }
    }

    func insertNewest(_ message: LabRowItem) {
        controllerMerge(inserted: [(1, message)])
    }

    func update(_ id: String, height: CGFloat? = nil, widget: Bool? = nil, color: String?? = nil) {
        guard let current = table.item(stableId: AnyHashable(id)) as? LabRowItem, let index = table.index(of: current) else {
            return
        }
        let next = LabRowItem(table.frame.size, id: id, colorName: color ?? current.colorName, outgoing: current.outgoing, order: current.order, height: height ?? current.box.value, widget: widget ?? current.widget)
        controllerMerge(updated: [(index, next)])
    }

    func directUpdate(_ id: String, height: CGFloat, animated: Bool = true) {
        guard let current = table.item(stableId: AnyHashable(id)) as? LabRowItem, let index = table.index(of: current) else {
            return
        }
        if !animated {
            snapping = true
            expectJump()
        }
        defer {
            snapping = false
        }
        let next = LabRowItem(table.frame.size, id: id, colorName: current.colorName, outgoing: current.outgoing, order: current.order, height: height, widget: current.widget)
        table.merge(with: TableUpdateTransition(deleted: [], inserted: [], updated: [(index, next)], animated: animated))
    }

    func refreshVisible(_ id: String, height: CGFloat) {
        guard let current = table.item(stableId: AnyHashable(id)) as? LabRowItem, let index = table.index(of: current) else {
            return
        }
        let next = LabRowItem(table.frame.size, id: id, colorName: current.colorName, outgoing: current.outgoing, order: current.order, height: height, widget: current.widget)
        reading.cancelGlides()
        table.merge(with: TableUpdateTransition(deleted: [], inserted: [], updated: [(index, next)], animated: false, state: .saveVisible(.lower, false)))
    }

    func grow(_ id: String, by delta: CGFloat) {
        guard let current = table.item(stableId: AnyHashable(id)) as? LabRowItem, let index = table.index(of: current) else {
            return
        }
        current.box.value = max(20, current.box.value + delta)
        table.noteHeightOfRow(index, true)
    }

    func remove(_ id: String) {
        guard let current = table.item(stableId: AnyHashable(id)), let index = table.index(of: current) else {
            return
        }
        controllerMerge(deleted: [index])
    }

    func setInput(_ base: CGFloat) {
        guard base != box.base else {
            return
        }
        expectTurn()
        let time = CACurrentMediaTime()
        audited(at: time) {
            reading.perform(at: time) {
                box.base = base
                if reading.isActive, let target = reading.required() {
                    reading.adopt(target)
                }
                if let spacer = table.item(stableId: AnyHashable("bottom")), let index = table.index(of: spacer) {
                    table.noteHeightOfRow(index, false)
                }
            }
        }
    }

    func resize(height: CGFloat) {
        expectJump()
        var frame = window.frame
        frame.size.height += height - content.frame.height
        window.setFrame(frame, display: true)
        content.frame = NSMakeRect(0, 0, frame.width, height)
        table.frame = content.bounds
        reading.update()
    }

    func scrollToBottomAnimated() {
        expectTurn()
        table.clipView.scroll(to: NSMakePoint(0, 0), animated: true)
    }

    func clearAll() {
        let count = table.count
        guard count > 1 else {
            return
        }
        controllerMerge(deleted: Array(1 ..< count))
    }

    func scrollUp(_ amount: CGFloat) {
        expectJump()
        table.clipView.updateBounds(to: NSMakePoint(0, amount))
        syncFlights()
    }

    var structuralChanges: [Double] = []
    var snapping = false
    var lastTick: Double?
    var classChanges: [AnyHashable: Double] = [:]
    var maxOverlap: CGFloat = 0
    var expectedJumps: [Double] = []
    var expectedTurns: [Double] = []

    func expectJump() {
        expectedJumps.append(now)
    }

    func expectTurn() {
        expectedTurns.append(now)
    }

    var trajectories: [String: [(Double, CGFloat)]] = [:]

    func presentationShift(_ layer: CALayer?, flipped: Bool) -> CGFloat {
        guard let layer, let presentation = layer.presentation() else {
            return 0
        }
        let delta = presentation.position.y - layer.position.y
        return flipped ? delta : -delta
    }

    func trace() {
        let time = now
        var document = presentationShift(table.documentView?.layer, flipped: table.clipView.isFlipped)
        if let clipLayer = table.clipView.layer, let clipPresentation = clipLayer.presentation() {
            let delta = clipPresentation.bounds.minY - clipLayer.bounds.minY
            document += table.clipView.isFlipped ? -delta : delta
        }
        let media = CACurrentMediaTime()
        let viewport = table.frame.height
        checkAdjacency(document: document)
        let range = table.visibleRows(2000)
        if range.location != NSNotFound {
            for index in range.location ..< range.location + range.length where index < table.count {
                let item = table.item(at: index)
                guard item.stableId != AnyHashable("bottom"), let top = modelTop(item.stableId) else {
                    continue
                }
                if flights.contains(where: { !$0.finished && AnyHashable($0.id) == item.stableId }) {
                    continue
                }
                let height = table.rectOf(index: index).height
                var expectedRow = reading.offset(for: item.stableId, at: media) - (reading.glide?.state(at: media).offset ?? 0)
                let visual = top + document + expectedRow
                guard visual + height > 0, visual < viewport else {
                    continue
                }
                guard let layer = item.view?.layer else {
                    violate("row \(item.stableId) is on screen at \(Int(visual)) but has no view")
                    continue
                }
                let row = presentationShift(layer, flipped: table.documentView?.isFlipped == true)
                for lag in [0.003, 0.006, 0.0085, 0.012] where abs(row - expectedRow) > 0.75 {
                    let candidate = reading.offset(for: item.stableId, at: media - lag) - (reading.glide?.state(at: media - lag).offset ?? 0)
                    if abs(row - candidate) < abs(row - expectedRow) {
                        expectedRow = candidate
                    }
                }
                if abs(row - expectedRow) > 0.75 {
                    violate(String(format: "row %@ shows residual %.2f, expected %.2f", "\(item.stableId)", row, expectedRow))
                }
            }
        }
        for message in messages {
            guard let name = message.colorName, tracked.contains(name) else {
                continue
            }
            if let flight = flights.first(where: { !$0.finished && $0.id == message.id }) {
                let shift = presentationShift(flight.container.layer, flipped: content.isFlipped)
                let bubbleTop = flight.bubble.layer?.presentation()?.frame.minY ?? flight.bubble.frame.minY
                trajectories[name, default: []].append((time, flight.container.frame.minY + shift + bubbleTop))
                continue
            }
            guard let top = modelTop(message.stableId), let index = table.index(of: message) else {
                continue
            }
            let row = presentationShift(message.view?.layer, flipped: table.documentView?.isFlipped == true)
            var bubbleTop: CGFloat = 0
            if let view = message.view as? LabRowView, view.bubble.superview === view {
                bubbleTop = view.bubble.layer?.presentation()?.frame.minY ?? view.bubble.frame.minY
            }
            let visual = top + document + row + bubbleTop
            guard visual + table.rectOf(index: index).height > 0, visual < viewport else {
                trajectories[name, default: []].append((time, .nan))
                continue
            }
            trajectories[name, default: []].append((time, visual))
        }
    }

    func checkAdjacency(document: CGFloat) {
        let time = now
        let viewport = table.frame.height
        let recentStructure = structuralChanges.contains(where: { time - $0 < 0.7 && time >= $0 })
        var bubbles: [(id: AnyHashable, top: CGFloat, bottom: CGFloat)] = []
        let range = table.visibleRows(2000)
        guard range.location != NSNotFound else {
            return
        }
        for index in range.location ..< range.location + range.length where index < table.count {
            guard let item = table.item(at: index) as? LabRowItem, let view = item.view as? LabRowView, view.bubble.superview === view, let top = modelTop(item.stableId) else {
                continue
            }
            if let changed = classChanges[item.stableId], time - changed < 0.35 {
                return
            }
            let rowTop = top + document + presentationShift(view.layer, flipped: table.documentView?.isFlipped == true)
            let frame = view.bubble.layer?.presentation()?.frame ?? view.bubble.frame
            let bubbleTop = rowTop + frame.minY
            let bubbleBottom = rowTop + frame.maxY
            guard bubbleBottom > 0, bubbleTop < viewport else {
                continue
            }
            bubbles.append((item.stableId, bubbleTop, bubbleBottom))
        }
        bubbles.sort { $0.top < $1.top }
        for (upper, lower) in zip(bubbles, bubbles.dropFirst()) {
            let gap = lower.top - upper.bottom
            if gap < 5 {
                if verbose, maxOverlap == 0, let upperItem = table.item(stableId: upper.id) as? LabRowItem, let upperView = upperItem.view as? LabRowView, let lowerItem = table.item(stableId: lower.id), let lowerView = lowerItem.view {
                    let bubbleLayer = upperView.bubble.layer
                    log("overlap detail: upper model h \(upperItem.box.value) bubble model \(upperView.bubble.frame) pres \(bubbleLayer?.presentation()?.frame ?? .zero) keys \(bubbleLayer?.animationKeys() ?? []); lower keys \(lowerView.layer?.animationKeys() ?? []) shift \(presentationShift(lowerView.layer, flipped: false))")
                }
                maxOverlap = max(maxOverlap, 6 - gap)
                violate(String(format: "%@ overlaps %@ by %.2fpt", "\(upper.id)", "\(lower.id)", 6 - gap))
            } else if gap > 7, !recentStructure {
                violate(String(format: "hole of %.2fpt between %@ and %@", gap - 6, "\(upper.id)", "\(lower.id)"))
            }
        }
    }

    func smoothness(_ series: [(Double, CGFloat)], name: String) -> (pops: Int, reversals: Int, maxStep: CGFloat, notes: [String]) {
        var notes: [String] = []
        var steps: [(Double, CGFloat)] = []
        var segmentStart: [Bool] = []
        if series.count > 1 {
            for index in 1 ..< series.count where !series[index].1.isNaN && !series[index - 1].1.isNaN {
                segmentStart.append(steps.isEmpty || index < 2 || series[index - 2].1.isNaN)
                steps.append((series[index].0, series[index].1 - series[index - 1].1))
            }
        }
        func expected(_ list: [Double], _ time: Double, _ window: Double) -> Bool {
            return list.contains(where: { abs($0 - time) <= window })
        }
        var pops = 0
        var maxStep: CGFloat = 0
        for (index, step) in steps.enumerated() {
            maxStep = max(maxStep, abs(step.1))
            guard index > 0, index + 1 < steps.count, !segmentStart[index], !segmentStart[index + 1] else {
                continue
            }
            let previous = abs(steps[index - 1].1)
            let next = abs(steps[index + 1].1)
            if abs(step.1) > 3 * max(previous, next) + 8, !expected(expectedJumps, step.0, 0.03) {
                pops += 1
                if notes.count < 4 {
                    notes.append(String(format: "pop %@ at %.3fs by %.1f (neighbours %.1f / %.1f)", name, step.0, step.1, previous, next))
                }
            }
        }
        var reversals = 0
        var direction: CGFloat = 0
        var travelled: CGFloat = 0
        var lastMove: Double = 0
        var lastStep: CGFloat = 0
        for step in steps {
            guard abs(step.1) >= 0.5 else {
                continue
            }
            if step.0 - lastMove > 0.06 {
                direction = 0
                travelled = 0
            }
            lastMove = step.0
            let sign: CGFloat = step.1 > 0 ? 1 : -1
            let previousStep = lastStep
            lastStep = step.1
            if direction != 0, sign != direction {
                let abrupt = min(abs(previousStep), abs(step.1)) > 4
                if abrupt, travelled >= 2, !expected(expectedTurns, step.0, 0.12), !expected(expectedJumps, step.0, 0.05) {
                    reversals += 1
                    if notes.count < 6 {
                        notes.append(String(format: "reversal %@ at %.3fs after %.1fpt", name, step.0, travelled))
                    }
                }
                travelled = 0
            }
            direction = sign
            travelled += abs(step.1)
        }
        return (pops, reversals, maxStep, notes)
    }

    func send(_ id: String, color: String, height: CGFloat = 44) {
        pendingFlight = id
        insertNewest(item(id, color: color, outgoing: true, height: height))
    }

    func startPendingFlight() {
        guard let id = pendingFlight else {
            return
        }
        pendingFlight = nil
        guard let item = table.item(stableId: AnyHashable(id)) as? LabRowItem, let rowView = item.view as? LabRowView, rowView.bubble.superview === rowView else {
            log("flight NOT started for \(id)")
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let frame = rowView.convert(rowView.bounds, to: content)
        let glide = reading.offset(for: AnyHashable(id))
        let container = View(frame: frame)
        container.backgroundColor = .clear
        container.layer?.masksToBounds = false
        content.addSubview(container)
        let bubble = rowView.bubble
        let bubbleFrame = bubble.frame
        bubble.removeFromSuperview()
        container.addSubview(bubble)
        bubble.frame = bubbleFrame
        let field = NSMakeRect(40, content.frame.height - 50, content.frame.width - 80, 40)
        let bubbleTop = frame.minY + bubbleFrame.minY
        let dy = field.minY - bubbleTop - glide
        let flight = Flight(id: id, container: container, bubble: bubble, rowView: rowView)
        flight.origin = glide
        flights.append(flight)
        reading.track(AnyHashable(id))
        if let layer = container.layer {
            let horizontal = CABasicAnimation(keyPath: "position.x")
            horizontal.fromValue = 30
            horizontal.toValue = 0
            horizontal.isAdditive = true
            horizontal.duration = 0.185
            horizontal.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(horizontal, forKey: "labFlightX")
            let vertical = CASpringAnimation(keyPath: "position.y")
            vertical.mass = 1
            vertical.stiffness = 272
            vertical.damping = 33
            vertical.fromValue = dy
            vertical.toValue = 0
            vertical.isAdditive = true
            vertical.duration = vertical.settlingDuration
            vertical.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + 0.07
            vertical.fillMode = .both
            vertical.isRemovedOnCompletion = false
            layer.add(vertical, forKey: "labFlightY")
            reading.follow(layer, id: AnyHashable(id), flipped: content.isFlipped, key: "labFlightGlide")
            reading.hold(layer, id: AnyHashable(id), origin: flight.origin, start: flight.start, delay: 0.07, flipped: content.isFlipped, key: "labFlightHold")
            let total = 0.07 + vertical.settlingDuration
            DispatchQueue.main.asyncAfter(deadline: .now() + total) { [weak self, weak flight] in
                if let self, let flight, !flight.finished {
                    self.finish(flight)
                }
            }
        }
        CATransaction.commit()
        let parts = reading.components(for: AnyHashable(id))
        log(String(format: "flight %@ starts dy=%.0f glide=%.0f doc %.1f/%.0f spring %.1f/%.0f content %.1f", id, dy, glide, parts.document.offset, parts.document.velocity, parts.spring.offset, parts.spring.velocity, parts.content))
    }

    func syncFlights() {
        for flight in flights where !flight.finished {
            guard let rowView = flight.rowView, let item = rowView.item, item.stableId == AnyHashable(flight.id) else {
                continue
            }
            let frame = rowView.convert(rowView.bounds, to: content)
            if verbose, abs(frame.minY - flight.container.frame.minY) > 1 {
                log("sync \(flight.id) container \(Int(flight.container.frame.minY)) -> \(Int(frame.minY))")
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if frame != flight.container.frame {
                flight.container.frame = frame
            }
            CATransaction.commit()
            if let layer = flight.container.layer {
                reading.follow(layer, id: AnyHashable(flight.id), flipped: content.isFlipped, key: "labFlightGlide")
                reading.hold(layer, id: AnyHashable(flight.id), origin: flight.origin, start: flight.start, delay: 0.07, flipped: content.isFlipped, key: "labFlightHold")
            }
        }
    }

    func flightVisualTop(_ flight: Flight) -> CGFloat? {
        guard let layer = flight.container.layer, let presentation = layer.presentation() else {
            return nil
        }
        let offset = presentation.position.y - layer.position.y
        return flight.container.frame.minY + (content.isFlipped ? offset : -offset)
    }

    func finish(_ flight: Flight) {
        guard !flight.finished else {
            return
        }
        flight.finished = true
        CATransaction.flush()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let rowView = flight.rowView, rowView.item?.stableId == AnyHashable(flight.id) {
            let containerVisual = flightVisualTop(flight)
            let rowVisual = modelTop(AnyHashable(flight.id)).map { $0 + reading.offset(for: AnyHashable(flight.id)) + table.frame.minY }
            if let containerVisual, let rowVisual {
                let gap = abs(containerVisual - rowVisual)
                if gap >= 0.75 {
                    violate("flight \(flight.id) handoff gap \(String(format: "%.2f", gap))pt")
                }
                log("flight \(flight.id) lands (handoff gap \(String(format: "%.2f", gap)))")
            }
            flight.bubble.removeFromSuperview()
            rowView.addSubview(flight.bubble)
            flight.bubble.frame = rowView.bubbleFrame(rowView.frame.size)
        }
        flight.container.removeFromSuperview()
        CATransaction.commit()
        flights.removeAll(where: { $0 === flight })
        reading.untrack(AnyHashable(flight.id))
    }

    func checkDrift() {
        let now = CACurrentMediaTime()
        if let layer = table.documentView?.layer, let presentation = layer.presentation() {
            let actual = presentation.position.y - layer.position.y
            let sign: CGFloat = table.clipView.isFlipped ? 1 : -1
            var drift = CGFloat.greatestFiniteMagnitude
            var expected: CGFloat = 0
            for lag in [0.0, 0.003, 0.006, 0.0085, 0.012] {
                let value = (reading.glide?.state(at: now - lag).offset ?? 0) * sign
                if abs(actual - value) < drift {
                    drift = abs(actual - value)
                    expected = value
                }
            }
            if layer.animation(forKey: ChatReadingSpace.glideKey) != nil || abs(actual) > 0.01 {
                if verbose, drift > 0.75 {
                    log(String(format: "drift %.2f actual %.2f expected %.2f", drift, actual, expected))
                }
                if drift > maxDrift, drift > 0.75 {
                    let glide = reading.glide
                    violate(String(format: "CA drift %.2f actual %.2f expected %.2f glide offset %.1f velocity %.1f age %.3f", drift, actual, expected, glide?.offset ?? 0, glide?.velocity ?? 0, now - (glide?.begin ?? now)))
                }
                maxDrift = max(maxDrift, drift)
            }
        }
    }

    func sample() {
        guard let capture, let image = capture(.null, 8, UInt32(window.windowNumber), 1 | 16)?.takeRetainedValue() else {
            return
        }
        let width = image.width, height = image.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else {
            return
        }
        let scale = CGFloat(height) / window.frame.height
        let x = width / 2
        var tops: [String: CGFloat] = [:]
        var bottoms: [String: CGFloat] = [:]
        for y in 0 ..< height {
            let offset = (y * width + x) * 4
            let r = data[offset] > 180, g = data[offset + 1] > 180, b = data[offset + 2] > 180
            guard r || g || b else {
                continue
            }
            for name in tracked {
                guard let key = palette[name]?.1, key.0 == r, key.1 == g, key.2 == b else {
                    continue
                }
                let value = CGFloat(y) / scale
                if tops[name] == nil {
                    tops[name] = value
                }
                bottoms[name] = value
            }
        }
        let flyingColors = Set(flights.filter { !$0.finished }.compactMap { flight in messages.first(where: { $0.id == flight.id })?.colorName })
        samples.append(Sample(time: now, tops: tops, bottoms: bottoms, flying: flyingColors))
    }

    func screenReport(name: String) -> (pops: Int, reversals: Int, maxStep: CGFloat, notes: [String]) {
        var series: [(Double, CGFloat)] = []
        let titlebar = window.frame.height - window.contentLayoutRect.height
        for sample in samples {
            if sample.flying.contains(where: { $0 != name }) {
                if let last = series.last, !last.1.isNaN {
                    series.append((sample.time, .nan))
                }
                continue
            }
            if let value = sample.tops[name], value <= titlebar + 2 {
                if let last = series.last, !last.1.isNaN {
                    series.append((sample.time, .nan))
                }
                continue
            }
            if let value = sample.tops[name] {
                if let last = series.last, !last.1.isNaN, abs(last.1 - value) < 0.01, sample.time - last.0 < 0.012 {
                    continue
                }
                series.append((sample.time, value))
            }
        }
        return smoothness(series, name: name)
    }

    func restCheck() {
        let now = CACurrentMediaTime()
        if let glide = reading.glide, !glide.isSettled(at: now) {
            violate("glide still moving at rest check")
        }
        if let layer = table.documentView?.layer, let presentation = layer.presentation(), abs(presentation.position.y - layer.position.y) > 0.25 {
            violate("document not at rest (\(presentation.position.y - layer.position.y))")
        }
        let range = table.visibleRows()
        if range.location != NSNotFound {
            for index in range.location ..< range.location + range.length where index < table.count {
                if let layer = table.item(at: index).view?.layer, let presentation = layer.presentation(), abs(presentation.position.y - layer.position.y) > 0.25 {
                    violate("row \(table.item(at: index).stableId) not at rest")
                }
            }
        }
        if let anchor = reading.anchor, reading.space > 0, let top = modelTop(anchor) {
            let expected = table.contentInsets.top + ChatReadingSpace.gap
            if abs(top - expected) > 1.5 {
                violate("anchor rests at \(top), expected \(expected)")
            }
        }
    }
}

struct Scenario {
    let name: String
    let history: Int
    let duration: Double
    let tracked: Set<String>
    let script: (Lab, (Double, @escaping () -> Void) -> Void) -> Void
}

func stream(_ lab: Lab, _ at: (Double, @escaping () -> Void) -> Void, id: String, from start: Double, lines: Int, every: Double = 0.045, line: CGFloat = 18) {
    for index in 0 ..< lines {
        at(start + Double(index) * every) {
            lab.grow(id, by: line)
        }
        if index % 2 == 0 {
            at(start + Double(index) * every + 0.02) {
                lab.update(id)
            }
        }
    }
}

func aiTurn(_ lab: Lab, _ at: (Double, @escaping () -> Void) -> Void, send: String, color: String, reply: String, replyColor: String, at start: Double, widget: String? = nil, lines: Int = 5, finalJump: CGFloat = 0) {
    at(start) {
        lab.log("send \(send)")
        lab.send(send, color: color)
    }
    at(start + 0.05) {
        lab.update(send)
    }
    let placeholder = widget ?? "\(reply)-think"
    at(start + 0.12) {
        lab.insertNewest(lab.item(placeholder, color: widget == nil ? nil : "white", outgoing: false, height: 40))
    }
    var t = start + 0.45
    if widget != nil {
        at(t) {
            lab.log("placeholder becomes the activity widget")
            lab.update(placeholder, height: 120, widget: true)
        }
        at(t + 0.25) {
            lab.directUpdate(placeholder, height: 160)
        }
        t += 0.4
    }
    at(t) {
        lab.log("reply \(reply) starts")
        if widget == nil {
            lab.remove(placeholder)
        }
        lab.insertNewest(lab.item(reply, color: replyColor, outgoing: false, height: 40))
    }
    stream(lab, at, id: reply, from: t + 0.06, lines: lines)
    if finalJump != 0 {
        at(t + 0.06 + Double(lines) * 0.045 + 0.1) {
            lab.log("reply \(reply) finishes as rich content")
            if let item = lab.table.item(stableId: AnyHashable(reply)) as? LabRowItem {
                lab.update(reply, height: item.box.value + finalJump, widget: true)
            }
        }
    }
}

let legacyMarkdown = CommandLine.arguments.contains("-legacyMarkdown")

func markdownStream(_ lab: Lab, _ at: (Double, @escaping () -> Void) -> Void, id: String, from start: Double, chunks: Int, height: CGFloat) {
    var height = height
    for index in 0 ..< chunks {
        let time = start + Double(index) * 0.05
        height += index % 3 == 0 ? 0 : 18
        let parsed = height
        if legacyMarkdown {
            let raw = parsed + (index % 4 == 3 ? 18 : 0)
            at(time) { lab.update(id, height: raw) }
            at(time + 0.006) { lab.refreshVisible(id, height: parsed) }
        } else {
            at(time + 0.006) { lab.update(id, height: parsed) }
        }
    }
}

func activityTurn(_ lab: Lab, _ at: (Double, @escaping () -> Void) -> Void, chunks: Int) {
    at(0.4) { lab.send("m1", color: "red") }
    at(0.45) { lab.update("m1") }
    at(0.55) { lab.insertNewest(lab.item("r1", color: "yellow", outgoing: false, height: 40)) }
    at(1.2) { lab.insertNewest(lab.item("a1", color: "white", outgoing: false, height: 30)) }
    markdownStream(lab, at, id: "r1", from: 1.8, chunks: chunks, height: 40)
    let end = 1.8 + Double(chunks) * 0.05 + 0.1
    at(end) { lab.log("activity turns into the final status"); lab.update("a1") }
    at(end + 1.5) { lab.log("settled activity is hidden"); lab.remove("a1") }
}

let scenarios: [Scenario] = [
    Scenario(name: "activity-below-stream", history: 3, duration: 5.8, tracked: ["red", "yellow", "white"], script: { lab, at in
        activityTurn(lab, at, chunks: 24)
    }),
    Scenario(name: "activity-below-overflow", history: 4, duration: 7.8, tracked: ["red", "yellow", "white"], script: { lab, at in
        activityTurn(lab, at, chunks: 64)
    }),
    Scenario(name: "basic-turns", history: 2, duration: 4.6, tracked: ["red", "yellow", "green", "cyan"], script: { lab, at in
        aiTurn(lab, at, send: "m1", color: "red", reply: "r1", replyColor: "yellow", at: 0.4)
        aiTurn(lab, at, send: "m2", color: "green", reply: "r2", replyColor: "cyan", at: 2.4)
    }),
    Scenario(name: "long-reply-overflow", history: 2, duration: 5.0, tracked: ["red", "yellow"], script: { lab, at in
        aiTurn(lab, at, send: "m1", color: "red", reply: "r1", replyColor: "yellow", at: 0.4, lines: 45, finalJump: 60)
    }),
    Scenario(name: "retarget-storm", history: 12, duration: 3.6, tracked: ["red", "yellow"], script: { lab, at in
        aiTurn(lab, at, send: "m1", color: "red", reply: "r1", replyColor: "yellow", at: 0.4, lines: 0)
        for frame in 0 ..< 150 {
            at(1.2 + Double(frame) / 120.0) {
                lab.grow("r1", by: frame % 3 == 0 ? 7 : 2)
            }
        }
    }),
    Scenario(name: "rapid-double-send", history: 4, duration: 4.4, tracked: ["red", "green", "yellow", "cyan"], script: { lab, at in
        aiTurn(lab, at, send: "m1", color: "red", reply: "r1", replyColor: "yellow", at: 0.4, lines: 3)
        aiTurn(lab, at, send: "m2", color: "green", reply: "r2", replyColor: "cyan", at: 0.58, lines: 4)
    }),
    Scenario(name: "send-during-stream", history: 4, duration: 4.8, tracked: ["red", "yellow", "green", "cyan"], script: { lab, at in
        aiTurn(lab, at, send: "m1", color: "red", reply: "r1", replyColor: "yellow", at: 0.4, lines: 30)
        aiTurn(lab, at, send: "m2", color: "green", reply: "r2", replyColor: "cyan", at: 1.35, lines: 4)
    }),
    Scenario(name: "widget-above-stream", history: 3, duration: 4.4, tracked: ["red", "white", "yellow"], script: { lab, at in
        aiTurn(lab, at, send: "m1", color: "red", reply: "r1", replyColor: "yellow", at: 0.4, widget: "w1", lines: 12)
        at(1.6) { lab.directUpdate("w1", height: 220) }
        at(1.75) { lab.expectTurn(); lab.directUpdate("w1", height: 130) }
        at(1.9) { lab.expectTurn(); lab.update("w1", height: 260) }
    }),
    Scenario(name: "widget-snap-resize", history: 3, duration: 4.0, tracked: ["red", "white", "yellow"], script: { lab, at in
        aiTurn(lab, at, send: "m1", color: "red", reply: "r1", replyColor: "yellow", at: 0.4, widget: "w1", lines: 10)
        at(1.6) { lab.directUpdate("w1", height: 230, animated: false) }
        at(1.66) { lab.directUpdate("w1", height: 250, animated: true) }
        at(1.70) { lab.expectTurn(); lab.directUpdate("w1", height: 180, animated: false) }
        at(2.0) { lab.directUpdate("w1", height: 300, animated: true) }
        at(2.08) { lab.expectTurn(); lab.directUpdate("w1", height: 200, animated: true) }
    }),
    Scenario(name: "widget-overflow", history: 6, duration: 4.4, tracked: ["red", "white", "yellow"], script: { lab, at in
        aiTurn(lab, at, send: "m1", color: "red", reply: "r1", replyColor: "yellow", at: 0.4, widget: "w1", lines: 26)
        at(1.7) { lab.directUpdate("w1", height: 300) }
        at(1.85) { lab.expectTurn(); lab.directUpdate("w1", height: 100) }
    }),
    Scenario(name: "silent-placeholder", history: 3, duration: 3.0, tracked: ["red"], script: { lab, at in
        at(0.4) { lab.send("m1", color: "red") }
        at(0.52) { lab.insertNewest(lab.item("think", color: "white", outgoing: false, height: 40)) }
        at(1.2) { lab.remove("think") }
        at(1.5) { lab.insertNewest(lab.item("err", color: "yellow", outgoing: false, height: 60)) }
    }),
    Scenario(name: "input-resize", history: 6, duration: 4.4, tracked: ["red", "yellow"], script: { lab, at in
        aiTurn(lab, at, send: "m1", color: "red", reply: "r1", replyColor: "yellow", at: 0.4, lines: 24)
        at(1.0) { lab.setInput(100) }
        at(1.3) { lab.setInput(140) }
        at(1.7) { lab.setInput(60) }
        at(2.4) { lab.setInput(120) }
        at(2.8) { lab.setInput(60) }
    }),
    Scenario(name: "window-resize", history: 4, duration: 4.0, tracked: ["red", "yellow"], script: { lab, at in
        aiTurn(lab, at, send: "m1", color: "red", reply: "r1", replyColor: "yellow", at: 0.4, lines: 8)
        at(0.55) { lab.resize(height: 560) }
        at(1.4) { lab.resize(height: 700) }
        at(1.6) { lab.resize(height: 640) }
    }),
    Scenario(name: "scrolled-up-reader", history: 14, duration: 4.0, tracked: ["red", "yellow"], script: { lab, at in
        aiTurn(lab, at, send: "m1", color: "red", reply: "r1", replyColor: "yellow", at: 0.4, widget: "w1", lines: 20)
        at(1.1) { lab.log("user scrolls up"); lab.scrollUp(260) }
        at(1.6) { lab.directUpdate("w1", height: 240) }
    }),
    Scenario(name: "long-history-send", history: 30, duration: 4.0, tracked: ["red", "green", "yellow"], script: { lab, at in
        aiTurn(lab, at, send: "m1", color: "red", reply: "r1", replyColor: "yellow", at: 0.4, lines: 6)
        at(2.2) { lab.send("m2", color: "green") }
    }),
    Scenario(name: "multiline-send", history: 6, duration: 3.6, tracked: ["red", "yellow", "green"], script: { lab, at in
        at(0.2) { lab.setInput(150) }
        at(0.6) {
            lab.send("m1", color: "red", height: 130)
            lab.setInput(60)
        }
        at(0.75) { lab.insertNewest(lab.item("r1", color: "yellow", outgoing: false, height: 40)) }
        stream(lab, at, id: "r1", from: 0.8, lines: 10)
        at(1.9) { lab.setInput(110) }
        at(2.3) {
            lab.send("m2", color: "green", height: 80)
            lab.setInput(60)
        }
    }),
    Scenario(name: "triple-send", history: 4, duration: 4.0, tracked: ["red", "green", "blue", "yellow"], script: { lab, at in
        at(0.40) { lab.send("m1", color: "red") }
        at(0.48) { lab.insertNewest(lab.item("t1", color: nil, outgoing: false, height: 40)) }
        at(0.50) { lab.send("m2", color: "green") }
        at(0.60) { lab.send("m3", color: "blue") }
        at(0.66) { lab.insertNewest(lab.item("t3", color: nil, outgoing: false, height: 40)) }
        at(1.30) { lab.remove("t1") }
        at(1.32) { lab.insertNewest(lab.item("r3", color: "yellow", outgoing: false, height: 40)) }
        stream(lab, at, id: "r3", from: 1.4, lines: 12)
    }),
    Scenario(name: "delete-anchor", history: 6, duration: 3.6, tracked: ["red", "yellow"], script: { lab, at in
        aiTurn(lab, at, send: "m1", color: "red", reply: "r1", replyColor: "yellow", at: 0.4, lines: 4)
        at(1.9) { lab.log("anchor deleted"); lab.remove("m1") }
    }),
    Scenario(name: "stop-generation", history: 6, duration: 3.6, tracked: ["red", "yellow"], script: { lab, at in
        aiTurn(lab, at, send: "m1", color: "red", reply: "r1", replyColor: "yellow", at: 0.4, lines: 14)
        at(1.6) {
            lab.log("stop: the partial reply is trimmed")
            lab.update("r1", height: 90)
        }
    }),
    Scenario(name: "scroll-back-animated", history: 16, duration: 4.0, tracked: ["red", "yellow"], script: { lab, at in
        aiTurn(lab, at, send: "m1", color: "red", reply: "r1", replyColor: "yellow", at: 0.4, lines: 40)
        at(1.3) { lab.log("user scrolls up"); lab.scrollUp(300) }
        at(1.7) { lab.log("user scrolls back down"); lab.scrollToBottomAnimated() }
    }),
    Scenario(name: "clear-history", history: 6, duration: 3.0, tracked: ["red", "yellow", "green"], script: { lab, at in
        aiTurn(lab, at, send: "m1", color: "red", reply: "r1", replyColor: "yellow", at: 0.4, lines: 3)
        at(1.8) { lab.log("chat cleared"); lab.clearAll() }
        at(2.2) { lab.send("m2", color: "green") }
    }),
    Scenario(name: "resize-during-flight", history: 6, duration: 3.6, tracked: ["red", "yellow"], script: { lab, at in
        aiTurn(lab, at, send: "m1", color: "red", reply: "r1", replyColor: "yellow", at: 0.4, lines: 6)
        at(0.52) { lab.resize(height: 520) }
        at(0.70) { lab.resize(height: 680) }
    }),
    Scenario(name: "old-edit-at-bottom", history: 8, duration: 3.6, tracked: ["red", "yellow"], script: { lab, at in
        aiTurn(lab, at, send: "m1", color: "red", reply: "r1", replyColor: "yellow", at: 0.4, lines: 30)
        at(1.5) { lab.update("old6", height: 140) }
        at(1.62) { lab.update("old7", height: 30) }
        at(1.7) { lab.update("old6", height: 56) }
    }),
]

registerPlaceholderImages()
let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let filter = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("-") })
let verbose = CommandLine.arguments.contains("-v")
let useCapture = !CommandLine.arguments.contains("-nocapture")
let strictScreen = CommandLine.arguments.contains("-strict")
let lateFlush = CommandLine.arguments.contains("-lateflush")
let queue = scenarios.filter { filter == nil || $0.name.contains(filter!) }
var failures = 0
var current: (Lab, Scenario, [(Double, () -> Void)])?
var nextIndex = 0

func startNext() {
    guard nextIndex < queue.count else {
        print(failures == 0 ? "ALL PASS (\(queue.count) scenarios)" : "FAILURES: \(failures)")
        exit(failures == 0 ? 0 : 1)
    }
    let scenario = queue[nextIndex]
    nextIndex += 1
    let lab = Lab(name: scenario.name, tracked: scenario.tracked)
    lab.populate(history: scenario.history)
    var script: [(Double, () -> Void)] = []
    scenario.script(lab) { time, action in
        script.append((time, action))
    }
    script.sort { $0.0 < $1.0 }
    current = (lab, scenario, script)
}

func finishCurrent() {
    guard let (lab, scenario, _) = current else {
        return
    }
    lab.restCheck()
    var screen: [String] = []
    var pops = 0, reversals = 0
    for name in scenario.tracked.sorted() {
        let report = lab.screenReport(name: name)
        pops += report.pops
        reversals += report.reversals
        screen.append("\(name) maxstep \(String(format: "%.1f", report.maxStep))")
        if verbose || report.pops > 0 || report.reversals > 0 {
            screen.append(contentsOf: report.notes.map { "      " + $0 })
        }
    }
    var tracePops = 0, traceReversals = 0
    var traced: [String] = []
    for name in scenario.tracked.sorted() {
        let report = lab.smoothness(lab.trajectories[name] ?? [], name: name)
        tracePops += report.pops
        traceReversals += report.reversals
        if verbose || report.pops > 0 || report.reversals > 0 {
            traced.append(contentsOf: report.notes)
        }
    }
    if lab.reading.unresolvedBegins > 0 {
        lab.violate("\(lab.reading.unresolvedBegins) content animation begins never resolved")
    }
    let ok = lab.violations.isEmpty && lab.foreign.isEmpty && lab.maxDrift < 0.75 && tracePops == 0 && traceReversals == 0 && (!strictScreen || (pops == 0 && reversals == 0))
    if !ok {
        failures += 1
    }
    print("\(ok ? "PASS" : "FAIL") \(scenario.name): performs \(lab.performs), continuity max \(String(format: "%.2f", lab.maxContinuity))pt, CA drift max \(String(format: "%.2f", lab.maxDrift))pt, foreign keys \(lab.foreign.sorted()), trace pops \(tracePops) reversals \(traceReversals), screen pops \(pops) reversals \(reversals)")
    for note in traced {
        print("    trace: " + note)
    }
    for violation in lab.violations.prefix(8) {
        print(String(format: "    %.3f %@", violation.time, violation.text))
    }
    if lab.violations.count > 8 {
        print("    ... \(lab.violations.count - 8) more")
    }
    print("    " + screen.joined(separator: "; "))
    if verbose {
        for event in lab.events {
            print(String(format: "    %.3f %@", event.0, event.1))
        }
    }
    if let dumpIndex = CommandLine.arguments.firstIndex(of: "-tdump"), dumpIndex + 3 < CommandLine.arguments.count {
        let name = CommandLine.arguments[dumpIndex + 1]
        let from = Double(CommandLine.arguments[dumpIndex + 2]) ?? 0
        let to = Double(CommandLine.arguments[dumpIndex + 3]) ?? 0
        var events = lab.events.sorted { $0.0 < $1.0 }[...]
        var previous: CGFloat?
        for point in lab.trajectories[name] ?? [] where point.0 >= from && point.0 <= to {
            while let event = events.first, event.0 <= point.0 {
                events = events.dropFirst()
                if event.0 >= from {
                    print(String(format: "    %.4f >> %@", event.0, event.1))
                }
            }
            print(String(format: "    %.4f %@ %7.2f  step %6.2f", point.0, name, point.1, point.1 - (previous ?? point.1)))
            previous = point.1
        }
        for violation in lab.violations where violation.time >= from && violation.time <= to {
            print(String(format: "    violation %.4f %@", violation.time, violation.text))
        }
    }
    if let dumpIndex = CommandLine.arguments.firstIndex(of: "-dump"), dumpIndex + 3 < CommandLine.arguments.count {
        let name = CommandLine.arguments[dumpIndex + 1]
        let from = Double(CommandLine.arguments[dumpIndex + 2]) ?? 0
        let to = Double(CommandLine.arguments[dumpIndex + 3]) ?? 0
        var events = lab.events.sorted { $0.0 < $1.0 }[...]
        for sample in lab.samples where sample.time >= from && sample.time <= to {
            while let event = events.first, event.0 <= sample.time {
                events = events.dropFirst()
                if event.0 >= from {
                    print(String(format: "    %.4f >> %@", event.0, event.1))
                }
            }
            let top = sample.tops[name].map { String(format: "%6.1f", $0) } ?? "     -"
            let bottom = sample.bottoms[name].map { String(format: "%6.1f", $0) } ?? "     -"
            print(String(format: "    %.4f %@ top %@ bottom %@", sample.time, name, top, bottom))
        }
    }
    lab.window.orderOut(nil)
    current = nil
}

startNext()
let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in
    guard let (lab, scenario, script) = current else {
        return
    }
    var remaining = script
    CATransaction.flush()
    lab.reading.synchronize()
    let time = lab.now
    if let last = lab.lastTick, time - last > 0.03 {
        lab.log(String(format: "main thread gap %.0f ms", (time - last) * 1000))
    }
    lab.lastTick = time
    lab.checkDrift()
    lab.trace()
    if useCapture {
        lab.sample()
    }
    while let first = remaining.first, first.0 <= time {
        remaining.removeFirst()
        current = (lab, scenario, remaining)
        first.1()
        if !lateFlush {
            CATransaction.flush()
        }
    }
    current = (lab, scenario, remaining)
    if time > scenario.duration {
        finishCurrent()
        startNext()
    }
}
RunLoop.main.add(timer, forMode: .common)
app.run()
