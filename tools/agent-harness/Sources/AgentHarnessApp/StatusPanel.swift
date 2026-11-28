import AppKit
import HarnessCore
import NeuralActivityUI
import Observation
import TGUIKit

struct StatusPanelCommand {
    enum Role: String {
        case attention
        case setup
        case start
        case stop
        case open
        case restart
        case check
        case quit
    }

    let role: Role
    let symbol: String
    let color: NSColor
    let title: String
    var shortcut: String?
    var enabled = true
    var stays = false
    let run: () -> Void
}

struct StatusPanelStat {
    let caption: String
    let value: String
    let section: Section
    let focus: String?
}

struct StatusPanelModel {
    var status: String
    var detail: String
    var color: NSColor
    var busy: Bool
    var stats: [StatusPanelStat]
    var groups: [[StatusPanelCommand]]
    var ready = false
    var working = false

    var shape: [[StatusPanelCommand.Role]] {
        return groups.map { $0.map(\.role) }
    }

    @MainActor
    static func make(_ controller: HarnessController, open: @escaping (Section?, String?) -> Void) -> StatusPanelModel {
        let telegram = controller.telegramConnected ? L10n.tr("settingsWindow.telegram.connected") : controller.telegramAppProblem.map { L10n.tr("statusPanel.telegram", L10n.argument(HomeSettingsPage.problemSummary($0).lowercased())) } ?? L10n.tr("settingsWindow.telegram.not.connected") //TODOLANG
        let model = !controller.model.isEmpty && controller.hasModelKey ? controller.model : nil
        let busy = controller.stopping || controller.isBusy
        let ready = controller.phase == .ready && !controller.stopping
        let stats = [
            StatusPanelStat(caption: L10n.tr("homePage.requests.today"), value: controller.dailyLimit > 0 ? L10n.tr("statusPanel.value", L10n.argument(controller.requestsToday), L10n.argument(controller.dailyLimit)) : "\(controller.requestsToday)", section: .model, focus: "model.dailyLimit"), //TODOLANG
            StatusPanelStat(caption: L10n.tr("homePage.plugins"), value: L10n.tr("statusPanel.value.1290", L10n.argument(controller.installedPlugins.count + controller.installedIntegrations.count)), section: .plugins, focus: nil), //TODOLANG
            StatusPanelStat(caption: L10n.tr("statusPanel.memories"), value: "\(controller.memories.count)", section: .memory, focus: "memory.list") //TODOLANG
        ]
        var agent: [StatusPanelCommand] = []
        if let attention = StatusBar.attention(controller) {
            agent.append(StatusPanelCommand(role: .attention, symbol: "exclamationmark.triangle.fill", color: SettingsColors.amber, title: attention.title, run: { open(attention.section, attention.focus) }))
        }
        if !HomeSettingsPage.setupDone(controller) {
            agent.append(StatusPanelCommand(role: .setup, symbol: "sparkles", color: SettingsColors.accent, title: L10n.tr("statusPanel.finish.setting.up"), run: { open(.overview, nil) })) //TODOLANG
        } else if controller.isRunning && controller.phase != .provisioning && controller.phase != .installingPlugin {
            agent.append(StatusPanelCommand(role: .stop, symbol: "stop.fill", color: SettingsColors.rose, title: L10n.tr("statusPanel.stop.agent"), enabled: !controller.stopping, stays: true, run: { controller.stop() })) //TODOLANG
        } else {
            agent.append(StatusPanelCommand(role: .start, symbol: "play.fill", color: SettingsColors.mint, title: L10n.tr("dictationOnboardingView.start.agent"), enabled: controller.canStart, stays: true, run: { controller.start() })) //TODOLANG
        }
        agent.append(StatusPanelCommand(role: .open, symbol: "macwindow", color: SettingsColors.accent, title: L10n.tr("statusPanel.open.dictator"), run: { open(nil, nil) })) //TODOLANG
        var app: [StatusPanelCommand] = []
        if let update = controller.appUpdateReady {
            app.append(StatusPanelCommand(role: .restart, symbol: "arrow.triangle.2.circlepath", color: SettingsColors.mint, title: L10n.tr("statusPanel.restart.to.update.to", L10n.argument(update.title)), run: { controller.installAppUpdate() })) //TODOLANG
        }
        let checks = controller.canUpdateApp && !controller.appUpdateChecking
        let check = {
            controller.checkForAppUpdates()
            open(.updates, nil)
        }
        app.append(StatusPanelCommand(role: .check, symbol: "arrow.down.circle", color: SettingsColors.violet, title: L10n.tr("statusPanel.check.for.updates"), enabled: checks, run: check)) //TODOLANG
        app.append(StatusPanelCommand(role: .quit, symbol: "power", color: NSColor(white: 0.62, alpha: 1), title: L10n.tr("statusPanel.quit.dictator"), shortcut: "⌘Q", run: { NSApp.terminate(nil) })) //TODOLANG
        return StatusPanelModel(status: HomeSettingsPage.status(controller), detail: [telegram, model].compactMap { $0 }.joined(separator: " · "), color: HomeSettingsPage.statusColor(controller), busy: busy, stats: stats, groups: [agent, app], ready: ready, working: ready && controller.working)
    }
}

class StatusPanelButton: SettingsPressControl {
    private var area: NSTrackingArea?
    private var hovered = false
    var entered: (() -> Void)?
    var released: ((NSPoint) -> Void)?

    var focused = false {
        didSet {
            if focused != oldValue {
                tone(animated: true)
            }
        }
    }

    var muted = false {
        didSet {
            if muted != oldValue {
                tone(animated: true)
            }
        }
    }

    var rest: NSColor {
        return .clear
    }

    var lit: NSColor {
        return presentation.colors.text.withAlphaComponent(0.08)
    }

    func tone(animated: Bool) {
        SettingsMotion.recolor(self, isEnabled && ((hovered && !muted) || focused) ? lit : rest, animated: animated)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area {
            removeTrackingArea(area)
        }
        let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .enabledDuringMouseDrag, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(next)
        area = next
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        if muted, hovered {
            entered?()
        }
    }

    override func mouseUp(with event: NSEvent) {
        let inside = mouseInside()
        super.mouseUp(with: event)
        if !inside {
            released?(event.locationInWindow)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard !hovered else { return }
        hovered = true
        entered?()
        tone(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        guard hovered else { return }
        hovered = false
        tone(animated: true)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            hovered = false
        }
    }
}

final class StatusPanelRow: StatusPanelButton {
    static let height: CGFloat = 36
    private let icon = ImageView(frame: NSMakeRect(0, 0, SettingsTheme.iconSize, SettingsTheme.iconSize))
    private let title = TextView()
    private let hint = TextView()
    private(set) var command: StatusPanelCommand?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        radius = 9
        layer?.cornerRadius = 9
        handleLongEvent = false
        title.userInteractionEnabled = false
        title.isSelectable = false
        hint.userInteractionEnabled = false
        hint.isSelectable = false
        addSubview(icon)
        addSubview(title)
        addSubview(hint)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let command {
            icon.image = SettingsTheme.icon(command.symbol, command.color, scale: window?.backingScaleFactor)
        }
    }

    func update(_ command: StatusPanelCommand, animated: Bool) {
        let changed = self.command.map { $0.title != command.title || $0.symbol != command.symbol } ?? false
        self.command = command
        isEnabled = command.enabled
        icon.contentGravity = .resize
        icon.image = SettingsTheme.icon(command.symbol, command.color, scale: window?.backingScaleFactor)
        let width = frame.width - 43 - 12
        var room = width
        if let shortcut = command.shortcut {
            let layout = TextViewLayout(L10n.directionalText(.initialize(string: shortcut, color: presentation.colors.grayText, font: .normal(12)), rtl: false), maximumNumberOfLines: 1, alignment: SettingsTheme.textAlignment)
            layout.measure(width: 80)
            hint.update(layout)
            room -= layout.layoutSize.width + 10
        } else {
            hint.update(nil)
        }
        hint.isHidden = command.shortcut == nil
        let layout = TextViewLayout(L10n.directionalText(.initialize(string: command.title, color: presentation.colors.text, font: .normal(13))), maximumNumberOfLines: 1, alignment: SettingsTheme.textAlignment)
        layout.measure(width: max(40, room))
        if animated, changed {
            SettingsMotion.fade(self)
        }
        title.update(layout)
        let strength: CGFloat = command.enabled ? 1 : 0.4
        icon.alphaValue = strength
        title.alphaValue = strength
        setAccessibilityLabel(command.title)
        toolTip = layout.isPerfectSized ? nil : command.title
        tone(animated: false)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        defer { SettingsTheme.mirrorSubviews(in: self) }
        let side = SettingsTheme.iconSize
        icon.frame = NSMakeRect(7, (frame.height - side) / 2, side, side)
        title.setFrameOrigin(NSMakePoint(43, floor((frame.height - title.frame.height) / 2)))
        hint.setFrameOrigin(NSMakePoint(frame.width - hint.frame.width - 10, floor((frame.height - hint.frame.height) / 2)))
    }
}

final class StatusPanelTile: StatusPanelButton {
    static let height: CGFloat = 54
    private let value = TextView()
    private let caption = TextView()
    private(set) var stat: StatusPanelStat?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        radius = 12
        layer?.cornerRadius = 12
        handleLongEvent = false
        for view in [value, caption] {
            view.userInteractionEnabled = false
            view.isSelectable = false
            addSubview(view)
        }
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var rest: NSColor {
        return presentation.colors.background
    }

    override var lit: NSColor {
        return presentation.colors.background.blended(withFraction: 0.08, of: presentation.colors.text) ?? presentation.colors.background
    }

    func update(_ stat: StatusPanelStat, animated: Bool) {
        let changed = self.stat?.value != stat.value
        self.stat = stat
        var number = TextViewLayout(L10n.directionalText(.initialize(string: stat.value, color: presentation.colors.text, font: .monospacedDigitSystemFont(ofSize: 16, weight: .semibold))), maximumNumberOfLines: 1, alignment: .center)
        number.measure(width: frame.width - 8)
        for size in [14, 12.5, 11] as [CGFloat] where !number.isPerfectSized {
            number = TextViewLayout(L10n.directionalText(.initialize(string: stat.value, color: presentation.colors.text, font: .monospacedDigitSystemFont(ofSize: size, weight: .semibold))), maximumNumberOfLines: 1, alignment: .center)
            number.measure(width: frame.width - 8)
        }
        if animated, changed {
            SettingsMotion.fade(value)
        }
        value.update(number)
        let label = TextViewLayout(L10n.directionalText(.initialize(string: stat.caption, color: presentation.colors.grayText, font: .normal(11))), maximumNumberOfLines: 1, alignment: .center)
        label.measure(width: frame.width - 6)
        caption.update(label)
        setAccessibilityLabel("\(stat.caption): \(stat.value)")
        tone(animated: false)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let height = value.frame.height + 2 + caption.frame.height
        let top = floor((frame.height - height) / 2)
        value.setFrameOrigin(NSMakePoint(floor((frame.width - value.frame.width) / 2), top))
        caption.setFrameOrigin(NSMakePoint(floor((frame.width - caption.frame.width) / 2), top + value.frame.height + 2))
    }
}

final class StatusPanelHeader: View {
    static let height: CGFloat = 72
    private static let mindFrame = NSMakeRect(2, 2, 68, 68)
    private static let mindSide: CGFloat = 58
    let icon = ImageView(frame: NSMakeRect(0, 0, 44, 44))
    private(set) var mind: ChatNeuralActivityView?
    private let title = TextView()
    private let dot = View(frame: NSMakeRect(0, 0, 8, 8))
    private let pulse = CALayer()
    private let status = TextView()
    private let detail = TextView()
    private var key = ""
    private var busy = false
    private var ready = false
    private var working = false

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        dot.layer?.cornerRadius = 4
        pulse.cornerRadius = 4
        pulse.bounds = CGRect(x: 0, y: 0, width: 8, height: 8)
        pulse.opacity = 0
        pulse.actions = ["position": NSNull(), "bounds": NSNull(), "backgroundColor": NSNull(), "hidden": NSNull()]
        layer?.addSublayer(pulse)
        addSubview(icon)
        for view in [title, status, detail] {
            view.userInteractionEnabled = false
            view.isSelectable = false
            addSubview(view)
        }
        addSubview(dot)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func isAccessibilityElement() -> Bool {
        return TGUIKitAccessibility.isEnabled
    }

    override func accessibilityChildren() -> [Any]? {
        return []
    }

    func update(_ model: StatusPanelModel, animated: Bool) {
        let next = [model.status, model.detail, model.color.hexString, "\(model.busy)", "\(model.ready)", "\(model.working)", presentation.colors.name, "\(SettingsTheme.monochrome)"].joined(separator: "|")
        guard next != key else { return }
        let first = key.isEmpty
        key = next
        icon.image = SettingsTheme.appIcon
        let woke = animated && !first && model.ready && !ready
        let stirred = animated && !first && model.working && !working
        ready = model.ready
        working = model.working
        let width = frame.width - 68 - 14
        do {
            let name = TextViewLayout(L10n.directionalText(.initialize(string: "Dictator", color: presentation.colors.text, font: .medium(14))), maximumNumberOfLines: 1, alignment: SettingsTheme.textAlignment) //TODOLANG
            name.measure(width: width)
            title.update(name)
        }
        let state = TextViewLayout(L10n.directionalText(.initialize(string: model.status, color: presentation.colors.text, font: .normal(12.5))), maximumNumberOfLines: 1, alignment: SettingsTheme.textAlignment)
        state.measure(width: width - 14)
        if animated, !first, status.textLayout?.attributedString.string != model.status {
            SettingsMotion.fade(status)
        }
        status.update(state)
        let line = TextViewLayout(L10n.directionalText(.initialize(string: model.detail, color: presentation.colors.grayText, font: .normal(11.5))), maximumNumberOfLines: 1, truncationType: .middle, alignment: SettingsTheme.textAlignment)
        line.measure(width: width)
        if animated, !first, detail.textLayout?.attributedString.string != model.detail {
            SettingsMotion.fade(detail)
        }
        detail.update(line)
        SettingsMotion.recolor(dot, model.color, animated: animated && !first, duration: SettingsMotion.duration)
        pulse.backgroundColor = model.color.cgColor
        busy = model.busy
        beat()
        think(animated: animated && !first)
        if woke {
            mind?.excite()
            mind?.layer?.settingsPop(from: 1.12, stiffness: 260, damping: 14)
        } else if stirred {
            mind?.excite()
        }
        setAccessibilityLabel(L10n.tr("statusPanel.dictator", L10n.argument(model.status), L10n.argument(model.detail))) //TODOLANG
        needsLayout = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        beat()
        think(animated: false)
    }

    private func think(animated: Bool) {
        guard SettingsMotion.enabled, window != nil, !key.isEmpty else {
            mind?.removeFromSuperview()
            mind = nil
            icon.isHidden = false
            return
        }
        icon.isHidden = true
        let fresh = mind == nil
        let view = mind ?? ChatNeuralActivityView(frame: StatusPanelHeader.mindFrame)
        view.color = SettingsTheme.monochrome ? presentation.colors.text : presentation.colors.accent
        view.isQuiet = !(working || busy)
        if fresh {
            view.cloudSide = StatusPanelHeader.mindSide
            addSubview(view, positioned: .below, relativeTo: icon)
            mind = view
        }
        let level: Float = ready ? 1 : busy ? 0.72 : 0.42
        guard let layer = view.layer, fresh || layer.opacity != level else { return }
        if animated, !fresh {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
            fade.toValue = level
            fade.duration = 0.5
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "level")
        }
        layer.opacity = level
    }

    override func mouseDown(with event: NSEvent) {
        if let mind, mind.frame.contains(convert(event.locationInWindow, from: nil)) {
            mind.excite()
        } else {
            super.mouseDown(with: event)
        }
    }

    private func beat() {
        pulse.removeAllAnimations()
        pulse.isHidden = !busy
        if busy, window != nil, SettingsMotion.enabled {
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 1
            scale.toValue = 2.6
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.55
            fade.toValue = 0
            let group = CAAnimationGroup()
            group.animations = [scale, fade]
            group.duration = 1.2
            group.repeatCount = .infinity
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            group.isRemovedOnCompletion = false
            pulse.add(group, forKey: "pulse")
        }
    }

    override func layout() {
        super.layout()
        defer { SettingsTheme.mirrorSubviews(in: self); pulse.position.x = SettingsTheme.isRTL ? bounds.width - pulse.position.x : pulse.position.x }
        icon.frame = NSMakeRect(14, 14, 44, 44)
        let left: CGFloat = 68
        let height = title.frame.height + 3 + status.frame.height + 1 + detail.frame.height
        let top = floor(14 + (44 - height) / 2)
        title.setFrameOrigin(NSMakePoint(left, top))
        status.setFrameOrigin(NSMakePoint(left + 14, title.frame.maxY + 3))
        detail.setFrameOrigin(NSMakePoint(left, status.frame.maxY + 1))
        dot.setFrameOrigin(NSMakePoint(left + 1, floor(status.frame.midY - 4)))
        pulse.position = CGPoint(x: dot.frame.midX, y: dot.frame.midY)
    }
}

final class StatusPanelView: View {
    static let width: CGFloat = 320
    private static let pad: CGFloat = 12
    let header = StatusPanelHeader(frame: NSMakeRect(0, 0, StatusPanelView.width, StatusPanelHeader.height))
    private var tiles: [StatusPanelTile] = []
    private var cards: [View] = []
    private var rows: [StatusPanelRow] = []
    private var sizes: [Int] = []
    private weak var chosen: StatusPanelButton?
    var activate: ((StatusPanelCommand) -> Void)?
    var visit: ((StatusPanelStat) -> Void)?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.cornerRadius = 16
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        addSubview(header)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var buttons: [StatusPanelButton] {
        return tiles + rows
    }

    private func blur() {
        chosen?.focused = false
        chosen = nil
        buttons.forEach { $0.muted = false }
    }

    func release(at point: NSPoint) -> Bool {
        var found = hitTest(superview?.convert(point, from: nil) ?? point)
        while let view = found, !(view is StatusPanelButton) {
            found = view.superview
        }
        guard let button = found as? StatusPanelButton, button.isEnabled, button.userInteractionEnabled else { return false }
        button.send(event: .Click)
        return true
    }

    func move(_ step: Int) {
        let all = buttons
        guard !all.isEmpty, step != 0 else { return }
        var index = all.firstIndex { $0 === chosen } ?? (step > 0 ? tiles.count - 1 : 0)
        for _ in all.indices {
            index = ((index + step) % all.count + all.count) % all.count
            if all[index].isEnabled {
                chosen?.focused = false
                chosen = all[index]
                all.forEach { $0.muted = true }
                all[index].focused = true
                return
            }
        }
    }

    func fire() -> Bool {
        guard let chosen, chosen.isEnabled, chosen.superview != nil else { return false }
        chosen.send(event: .Click)
        return true
    }

    private func press(_ row: StatusPanelRow) {
        guard let command = row.command, command.enabled else { return }
        activate?(command)
    }

    private func press(_ tile: StatusPanelTile) {
        guard let stat = tile.stat else { return }
        visit?(stat)
    }

    func update(_ model: StatusPanelModel, animated: Bool) -> CGFloat {
        backgroundColor = presentation.colors.listBackground
        cards.forEach { $0.backgroundColor = presentation.colors.background }
        layer?.borderColor = presentation.colors.text.withAlphaComponent(presentation.colors.isDark ? 0.12 : 0.08).cgColor
        let pad = StatusPanelView.pad
        let width = StatusPanelView.width
        header.update(model, animated: animated)
        if tiles.count != model.stats.count {
            blur()
            tiles.forEach { $0.removeFromSuperview() }
            let gap: CGFloat = 8
            let side = floor((width - pad * 2 - gap * CGFloat(max(0, model.stats.count - 1))) / CGFloat(max(1, model.stats.count)))
            tiles = model.stats.indices.map { index in
                let tile = StatusPanelTile(frame: SettingsTheme.directional(NSMakeRect(pad + CGFloat(index) * (side + gap), StatusPanelHeader.height, side, StatusPanelTile.height), in: width))
                tile.set(handler: { [weak self] control in
                    guard let self, let tile = control as? StatusPanelTile else { return }
                    self.press(tile)
                }, for: .Click)
                tile.entered = { [weak self] in self?.blur() }
                tile.released = { [weak self] point in _ = self?.release(at: point) }
                addSubview(tile)
                return tile
            }
        }
        for (tile, stat) in zip(tiles, model.stats) {
            tile.update(stat, animated: animated)
        }
        var top = StatusPanelHeader.height + (tiles.isEmpty ? 0 : StatusPanelTile.height + 10)
        if model.groups.map(\.count) != sizes {
            blur()
            sizes = model.groups.map(\.count)
            let old = cards
            cards = []
            rows = []
            for group in model.groups {
                let card = View(frame: NSMakeRect(pad, top, width - pad * 2, CGFloat(group.count) * StatusPanelRow.height + 8))
                card.backgroundColor = presentation.colors.background
                card.layer?.cornerRadius = 12
                card.layer?.masksToBounds = false
                for index in group.indices {
                    let row = StatusPanelRow(frame: NSMakeRect(4, 4 + CGFloat(index) * StatusPanelRow.height, card.frame.width - 8, StatusPanelRow.height))
                    row.set(handler: { [weak self] control in
                        guard let self, let row = control as? StatusPanelRow else { return }
                        self.press(row)
                    }, for: .Click)
                    row.entered = { [weak self] in self?.blur() }
                    row.released = { [weak self] point in _ = self?.release(at: point) }
                    card.addSubview(row)
                    rows.append(row)
                }
                addSubview(card)
                cards.append(card)
                top += card.frame.height + 8
            }
            for (index, card) in old.enumerated() {
                SettingsMotion.replace(card, with: index < cards.count ? cards[index] : nil, animated: animated)
            }
        } else {
            top = (cards.last?.frame.maxY ?? top) + 8
        }
        for (row, command) in zip(rows, model.groups.flatMap { $0 }) {
            row.update(command, animated: animated)
        }
        return top - 8 + pad
    }
}

final class StatusPanelWindow: NSPanel {
    var keys: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }

    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        _ = keys?(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), keys?(event) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class StatusPanel: NSObject, NSWindowDelegate {
    private var window: StatusPanelWindow?
    private var view: StatusPanelView?
    private var timer: Timer?
    private var monitors: [Any] = []
    private var watchers: [NSObjectProtocol] = []
    private var generation = 0
    private var top: CGFloat = 0
    private var opened: TimeInterval = 0
    private var stayed: TimeInterval = 0
    private(set) var closedAt: TimeInterval = 0
    private(set) var dismissedAt: TimeInterval = 0
    var yieldsPressToSource = true
    private var navigate: ((Section?, String?) -> Void)?
    private var closed: (() -> Void)?
    private weak var controller: HarnessController?
    private weak var source: NSWindow?

    var isOpen: Bool {
        return window != nil
    }

    var frame: NSRect? {
        return window?.frame
    }

    func open(under anchor: NSRect, source: NSWindow?, controller: HarnessController, navigate: @escaping (Section?, String?) -> Void, closed: @escaping () -> Void) {
        close(animated: false)
        self.controller = controller
        self.source = source
        self.navigate = navigate
        self.closed = closed
        let view = StatusPanelView(frame: NSMakeRect(0, 0, StatusPanelView.width, 300))
        view.activate = { [weak self] command in self?.run(command) }
        view.visit = { [weak self] stat in self?.go(stat.section, stat.focus) }
        self.view = view
        let height = view.update(model(), animated: false)
        let screen = source?.screen ?? NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? anchor
        top = min(anchor.minY, visible.maxY) - 6
        let left = min(max(anchor.midX - StatusPanelView.width / 2, visible.minX + 8), visible.maxX - StatusPanelView.width - 8)
        let panel = StatusPanelWindow(contentRect: NSMakeRect(round(left), round(top - height), StatusPanelView.width, height), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isFloatingPanel = true
        panel.worksWhenModal = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary, .moveToActiveSpace]
        panel.delegate = self
        panel.keys = { [weak self] event in self?.key(event) ?? false }
        panel.setAccessibilityLabel("Dictator") //TODOLANG
        let host = View(frame: NSMakeRect(0, 0, StatusPanelView.width, height))
        host.backgroundColor = .clear
        view.frame = host.bounds
        host.addSubview(view)
        panel.contentView = host
        window = panel
        opened = ProcessInfo.processInfo.systemUptime
        let moves = SettingsMotion.enabled
        panel.alphaValue = moves ? 0 : 1
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()
        if moves {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                panel.animator().alphaValue = 1
            }
            if let layer = view.layer {
                let origin = min(max(anchor.midX - round(left), 28), StatusPanelView.width - 28)
                let pop = CASpringAnimation(keyPath: "transform")
                pop.fromValue = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(origin, 0, 0), 0.94, 0.94, 1), -origin, 0, 0)
                pop.toValue = CATransform3DIdentity
                pop.mass = 1
                pop.stiffness = 520
                pop.damping = 36
                pop.duration = pop.settlingDuration
                layer.add(pop, forKey: "pop")
            }
        }
        generation += 1
        watch()
        let next = Timer(timeInterval: HarnessController.visibleRefresh, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.controller?.refreshNow()
                self?.refresh()
            }
        }
        RunLoop.main.add(next, forMode: .common)
        timer = next
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, !self.spares(event) else { return }
                self.dismiss(by: event)
            }
        }) {
            monitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let window = self.window else { return }
                if event.window !== window, !self.spares(event) {
                    self.dismiss(by: event)
                }
            }
            return event
        }) {
            monitors.append(monitor)
        }
        let center = NSWorkspace.shared.notificationCenter
        watchers.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, ProcessInfo.processInfo.systemUptime - self.opened > 0.5 else { return }
                self.close(animated: false)
            }
        })
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            watchers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.close(animated: false)
                }
            })
        }
    }

    func release(at point: NSPoint) {
        guard let window, let view, window.frame.contains(point) else { return }
        _ = view.release(at: window.convertPoint(fromScreen: point))
    }

    private func model() -> StatusPanelModel {
        guard let controller else {
            return StatusPanelModel(status: "", detail: "", color: .clear, busy: false, stats: [], groups: [])
        }
        return StatusPanelModel.make(controller, open: { [weak self] section, focus in self?.go(section, focus) })
    }

    private func watch() {
        let token = generation
        withObservationTracking {
            refresh()
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == token, self.window != nil else { return }
                self.watch()
            }
        }
    }

    private func refresh() {
        guard let view, let window else { return }
        let height = view.update(model(), animated: true)
        guard abs(height - window.frame.height) > 0.5 else { return }
        let frame = NSMakeRect(window.frame.minX, round(top - height), window.frame.width, height)
        window.setFrame(frame, display: true)
        window.contentView?.frame = NSMakeRect(0, 0, frame.width, height)
        view.frame = NSMakeRect(0, 0, frame.width, height)
        window.invalidateShadow()
    }

    func run(_ command: StatusPanelCommand) {
        if command.stays {
            let now = ProcessInfo.processInfo.systemUptime
            guard now - stayed > min(NSEvent.doubleClickInterval, 0.5) else { return }
            stayed = now
            command.run()
        } else {
            close(animated: false)
            command.run()
        }
    }

    private func go(_ section: Section?, _ focus: String?) {
        let navigate = self.navigate
        close(animated: false)
        navigate?(section, focus)
    }

    private func key(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == .command {
            let typed = [event.charactersIgnoringModifiers, event.characters].compactMap { $0?.lowercased() }
            if typed.contains("q") {
                close(animated: false)
                NSApp.terminate(nil)
                return true
            }
            if typed.contains("w") {
                close()
                return true
            }
            return false
        }
        switch event.keyCode {
        case 53:
            close()
            return true
        case 125, 124:
            view?.move(1)
            return true
        case 126, 123:
            view?.move(-1)
            return true
        case 48:
            view?.move(flags.contains(.shift) ? -1 : 1)
            return true
        case 36, 76, 49:
            return event.isARepeat || (view?.fire() ?? false)
        default:
            return false
        }
    }

    static func covers(_ frame: NSRect, _ point: NSPoint, top: CGFloat) -> Bool {
        return point.x >= frame.minX && point.x < frame.maxX && point.y >= frame.minY && point.y <= max(top, frame.maxY)
    }

    private func covers(_ point: NSPoint) -> Bool {
        guard let source else { return false }
        return StatusPanel.covers(source.frame, point, top: source.screen?.frame.maxY ?? source.frame.maxY)
    }

    private var overSource: Bool {
        return covers(NSEvent.mouseLocation)
    }

    static let sourceGrace: TimeInterval = 0.25

    static func spares(yields: Bool, aims: Bool, onSource: Bool, timestamp: TimeInterval, opened: TimeInterval) -> Bool {
        if yields {
            return aims
        }
        return timestamp <= opened || (onSource && timestamp <= opened + sourceGrace)
    }

    private func spares(_ event: NSEvent) -> Bool {
        return StatusPanel.spares(yields: yieldsPressToSource, aims: aimsAtSource(event), onSource: source != nil && event.window === source, timestamp: event.timestamp, opened: opened)
    }

    private func dismiss(by event: NSEvent) {
        if aimsAtSource(event) {
            dismissedAt = ProcessInfo.processInfo.systemUptime
        }
        close()
    }

    private func aimsAtSource(_ event: NSEvent) -> Bool {
        guard event.type != .otherMouseDown, let source else { return false }
        let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
        return event.window === source || covers(point) || overSource
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let window, notification.object as? NSWindow === window else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + (yieldsPressToSource && overSource ? 0.3 : 0)) { [weak self] in
            guard let self, self.window === window, !window.isKeyWindow else { return }
            self.close()
        }
    }

    func close(animated: Bool = true) {
        guard let window else { return }
        self.window = nil
        closedAt = ProcessInfo.processInfo.systemUptime
        generation += 1
        timer?.invalidate()
        timer = nil
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        watchers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        watchers = []
        window.delegate = nil
        window.keys = nil
        let view = self.view
        self.view = nil
        navigate = nil
        let closed = self.closed
        self.closed = nil
        if animated, SettingsMotion.enabled {
            window.ignoresMouseEvents = true
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.1
                window.animator().alphaValue = 0
            }, completionHandler: {
                window.orderOut(nil)
                view?.removeFromSuperview()
            })
        } else {
            window.orderOut(nil)
            view?.removeFromSuperview()
        }
        closed?()
    }
}
