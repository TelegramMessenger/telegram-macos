import AppKit
import Combine
import HarnessCore
import Observation
import ServiceManagement

@MainActor
enum AppPresence {
    static let key = "menuBarOnly"
    private(set) static var launchedAtLogin = false
    private static var keepAwake: KeepMacAwake?

    static func noteLaunch() {
        let event = NSAppleEventManager.shared().currentAppleEvent
        launchedAtLogin = event?.eventID == AEEventID(kAEOpenApplication) && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    static func opensWindowAtLaunch(_ controller: HarnessController) -> Bool {
        let done = HomeSettingsPage.setupDone(controller)
        return !(done && (menuBarOnly || launchedAtLogin))
    }

    static func refreshLoginItem(_ controller: HarnessController) {
        let on = SMAppService.mainApp.status == .enabled
        if controller.opensAtLogin != on {
            controller.opensAtLogin = on
        }
    }

    static func startKeepingAwake(_ controller: HarnessController) {
        if keepAwake == nil {
            let journal = controller.harness?.journal
            keepAwake = KeepMacAwake(defaults: .standard, client: IOKitPowerAssertionClient(), log: { journal?.log("app", $0) })
        }
        controller.keepsMacAwake = keepAwake?.isEnabled ?? false
    }

    static func setKeepsMacAwake(_ value: Bool, _ controller: HarnessController) {
        keepAwake?.setEnabled(value)
        controller.keepsMacAwake = keepAwake?.isEnabled ?? false
    }

    static func stopKeepingAwake() {
        keepAwake?.stop()
    }

    static func setOpensAtLogin(_ value: Bool, _ controller: HarnessController) {
        do {
            if value {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            controller.harness?.journal.log("app", "open at login: \(value ? "adding" : "removing") the login item failed (\((error as NSError).domain) \((error as NSError).code))")
        }
        refreshLoginItem(controller)
        guard controller.opensAtLogin != value else { return }
        if value {
            controller.message = L10n.tr("statusBar.allow.in.system.settings.general.login.items", L10n.argument(AppName.listed())) //TODOLANG
            SMAppService.openSystemSettingsLoginItems()
        } else {
            controller.message = L10n.tr("statusBar.couldn.t.remove.from.login.items.remove.it", L10n.argument(AppName.listed())) //TODOLANG
        }
    }

    static var menuBarOnly: Bool {
        return UserDefaults.standard.bool(forKey: key)
    }

    static func applyAtLaunch() {
        if !menuBarOnly {
            NSApp.setActivationPolicy(.regular)
        }
    }

    static func hidesFromDock(_ controller: HarnessController) -> Bool {
        let done = HomeSettingsPage.setupDone(controller)
        return menuBarOnly && done
    }

    static func setMenuBarOnly(_ value: Bool) {
        guard value != menuBarOnly else { return }
        UserDefaults.standard.set(value, forKey: key)
        sync(HarnessController.shared)
    }

    static func sync(_ controller: HarnessController) {
        let wanted: NSApplication.ActivationPolicy = hidesFromDock(controller) ? .accessory : .regular
        guard NSApp.activationPolicy() != wanted else { return }
        let front = NSApp.isActive ? NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.last { $0.isVisible && $0.canBecomeMain } : nil
        NSApp.setActivationPolicy(wanted)
        SettingsTheme.applyDockIcon()
        controller.harness?.journal.log("app", wanted == .accessory ? "kept in the menu bar only, the Dock icon is hidden" : "shown in the Dock")
        guard let front, front.isVisible else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            guard front.isVisible, NSApp.activationPolicy() == wanted else { return }
            NSApp.activate(ignoringOtherApps: true)
            front.makeKeyAndOrderFront(nil)
        }
    }
}

struct StatusAttention {
    let title: String
    let section: Section
    let focus: String?
}

enum AppGlyph {
    private static let origin = CGPoint(x: 170.667, y: 199.111)
    private static let extent: CGFloat = 682.667
    private static let petals = [
        "M170.667 312.889C170.667 375.727 221.607 426.667 284.444 426.667C344.163 426.667 400.3 442.003 449.132 468.952C471.784 481.453 492.864 496.454 512 513.581C581.831 576.081 625.778 666.909 625.778 768C625.778 658.295 607.146 555.842 574.868 468.952C557.574 422.397 536.362 380.309 512 343.968C461.945 269.301 398.591 218.891 328.589 203.825C327.801 203.656 327.012 203.491 326.222 203.33C312.53 200.545 298.588 199.111 284.444 199.111C221.607 199.111 170.667 250.051 170.667 312.889Z",
        "M853.333 312.889C853.333 375.727 802.393 426.667 739.556 426.667C679.837 426.667 623.7 442.003 574.868 468.952C552.216 481.453 531.136 496.454 512 513.581C442.169 576.081 398.222 666.909 398.222 768C398.222 658.295 416.854 555.842 449.132 468.952C466.426 422.397 487.638 380.309 512 343.968C562.055 269.301 625.409 218.891 695.411 203.825C696.199 203.656 696.988 203.491 697.778 203.33C711.47 200.545 725.412 199.111 739.556 199.111C802.393 199.111 853.333 250.051 853.333 312.889Z"
    ]
    private static let lens = "M695.411 203.825C625.41 218.891 562.055 269.301 512 343.968C462.194 269.672 399.221 219.393 329.634 204.053C388.762 216.137 449.19 222.222 511.942 222.222C575.733 222.222 635.392 216.302 695.411 203.825Z"
    private static let drop = "M512 881.779C574.838 881.779 625.778 830.839 625.778 768.001C625.778 666.91 581.831 576.082 512 513.582C442.169 576.082 398.222 666.91 398.222 768.001C398.222 830.839 449.162 881.779 512 881.779Z"

    static func path(_ data: String, in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        var command = ""
        var numbers: [CGFloat] = []
        func point(_ index: Int) -> CGPoint {
            return CGPoint(x: rect.minX + (numbers[index] - origin.x) / extent * rect.width, y: rect.maxY - (numbers[index + 1] - origin.y) / extent * rect.height)
        }
        func flush() {
            if command == "M", numbers.count >= 2 {
                path.move(to: point(0))
            } else if command == "C" {
                for start in stride(from: 0, to: numbers.count - 5, by: 6) {
                    path.addCurve(to: point(start + 4), control1: point(start), control2: point(start + 2))
                }
            }
            numbers = []
        }
        let spaced = data.replacingOccurrences(of: "M", with: " M ").replacingOccurrences(of: "C", with: " C ").replacingOccurrences(of: "Z", with: " Z ")
        for token in spaced.split(separator: " ") {
            if let number = Double(token) {
                numbers.append(CGFloat(number))
            } else {
                flush()
                command = String(token)
                if command == "Z" {
                    path.closeSubpath()
                }
            }
        }
        flush()
        return path
    }

    static func image(dimmed: Bool, badge: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let rect = bounds.insetBy(dx: 1.5, dy: 1.5)
            let strength: CGFloat = dimmed ? 0.45 : 1
            context.setFillColor(NSColor.black.withAlphaComponent(0.72 * strength).cgColor)
            for petal in petals {
                context.addPath(path(petal, in: rect))
                context.fillPath()
            }
            context.setFillColor(NSColor.black.withAlphaComponent(strength).cgColor)
            context.addPath(path(lens, in: rect))
            context.addPath(path(drop, in: rect))
            context.fillPath()
            if badge {
                let center = CGPoint(x: bounds.maxX - 3.5, y: bounds.minY + 3.5)
                context.setBlendMode(.clear)
                context.fillEllipse(in: CGRect(x: center.x - 4.5, y: center.y - 4.5, width: 9, height: 9))
                context.setBlendMode(.normal)
                context.setFillColor(NSColor.black.cgColor)
                context.fillEllipse(in: CGRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6))
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

@MainActor
private final class StatusIconMotion {
    enum Mode: Equatable {
        case still
        case working
        case recording
    }

    private let host = CALayer()
    private var mode = Mode.still
    private var ink = NSColor.black
    private var watch: NSKeyValueObservation?

    func attach(_ button: NSStatusBarButton) {
        button.wantsLayer = true
        guard host.superlayer == nil, let layer = button.layer else { return }
        layer.masksToBounds = false
        host.frame = layer.bounds
        layer.addSublayer(host)
        watch = button.observe(\.effectiveAppearance) { [weak self, weak button] _, _ in
            DispatchQueue.main.async {
                guard let self, let button else { return }
                let mode = self.mode
                self.mode = .still
                self.set(mode, button)
            }
        }
    }

    static func empty() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in true }
        image.isTemplate = true
        return image
    }

    func set(_ next: Mode, _ button: NSStatusBarButton) {
        attach(button)
        let dark = button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark]).map { $0 == .darkAqua || $0 == .vibrantDark } ?? false
        let color = dark ? NSColor.white : NSColor.black
        guard next != mode || color != ink else { return }
        mode = next
        ink = color
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        host.frame = button.layer?.bounds ?? host.frame
        host.sublayers?.forEach { $0.removeFromSuperlayer() }
        let center = CGPoint(x: host.bounds.midX, y: host.bounds.midY)
        switch next {
        case .still:
            break
        case .working:
            let radius: CGFloat = 9.5
            let path = CGMutablePath()
            path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            for (index, look) in [(3.0, 1.0), (2.4, 0.5), (1.8, 0.25)].enumerated() {
                let dot = CALayer()
                dot.bounds = CGRect(x: 0, y: 0, width: look.0, height: look.0)
                dot.cornerRadius = look.0 / 2
                dot.backgroundColor = color.cgColor
                dot.opacity = Float(look.1)
                dot.position = CGPoint(x: center.x + radius, y: center.y)
                host.addSublayer(dot)
                let orbit = CAKeyframeAnimation(keyPath: "position")
                orbit.path = path
                orbit.calculationMode = .paced
                orbit.duration = 1.3
                orbit.repeatCount = .infinity
                orbit.isRemovedOnCompletion = false
                orbit.timeOffset = 1.3 - Double(index) * 0.075
                dot.add(orbit, forKey: "orbit")
            }
        case .recording:
            let heights: [[CGFloat]] = [[4, 11, 6, 9, 4], [9, 4, 12, 5, 9], [5, 12, 4, 10, 5], [10, 5, 8, 4, 10]]
            let durations = [0.62, 0.74, 0.56, 0.68]
            for index in 0 ..< 4 {
                let bar = CALayer()
                bar.bounds = CGRect(x: 0, y: 0, width: 2, height: heights[index][0])
                bar.cornerRadius = 1
                bar.backgroundColor = color.cgColor
                bar.position = CGPoint(x: center.x - 6 + CGFloat(index) * 4, y: center.y)
                host.addSublayer(bar)
                let wave = CAKeyframeAnimation(keyPath: "bounds.size.height")
                wave.values = heights[index]
                wave.duration = durations[index]
                wave.repeatCount = .infinity
                wave.isRemovedOnCompletion = false
                wave.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: heights[index].count - 1)
                bar.add(wave, forKey: "wave")
            }
        }
        CATransaction.commit()
    }

    func bounce(_ button: NSStatusBarButton) {
        attach(button)
        guard let layer = button.layer else { return }
        let hop = CAKeyframeAnimation(keyPath: "transform.translation.y")
        let up: CGFloat = button.isFlipped ? 3 : -3
        hop.values = [0, up, 0, up * 0.45, 0]
        hop.keyTimes = [0, 0.28, 0.56, 0.78, 1]
        hop.duration = 0.62
        hop.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 4)
        layer.add(hop, forKey: "hop")
    }
}

@MainActor
final class StatusBar: NSObject {
    static let shared = StatusBar()

    private struct Look: Equatable {
        var recording: Bool
        var dimmed: Bool
        var badge: Bool
        var tip: String
        var working: Bool
        var moves: Bool
        var update: Int?
    }

    private let motion = StatusIconMotion()

    var iconFrame: NSRect? {
        guard let window = item?.button?.window, window.isVisible, item?.isVisible == true else { return nil }
        return window.frame
    }

    private var item: NSStatusItem?
    private let panel = StatusPanel()
    private var press: Any?
    private var held = false
    private var sessions = false
    private var release: Any?
    private var lastBegan: TimeInterval = 0

    enum Begin: Equatable {
        case ignore
        case refuse
        case show
    }

    enum Wait: Equatable {
        case again(releasedAt: TimeInterval?)
        case decide
        case giveUp
    }
    private var look: Look?
    private var dictation: AnyCancellable?
    private var appearance: NSKeyValueObservation?

    static func attention(_ controller: HarnessController) -> StatusAttention? {
        if !controller.secretRequests.isEmpty {
            let count = controller.secretRequests.count
            return StatusAttention(title: count == 1 ? L10n.tr("statusBar.the.agent.asked.for.a.secret") : L10n.tr("statusBar.the.agent.asked.for.secrets", count), section: .secrets, focus: "secrets.requests") //TODOLANG
        }
        if let problem = controller.telegramAppProblem {
            return StatusAttention(title: L10n.tr("statusBar.telegram", L10n.argument(HomeSettingsPage.problemSummary(problem))), section: .overview, focus: nil) //TODOLANG
        }
        if HomeSettingsPage.signedOut(controller) {
            return StatusAttention(title: L10n.tr("statusBar.sign.in.to.chatgpt.again"), section: .model, focus: nil) //TODOLANG
        }
        if controller.phase == .failed || controller.incidents.contains(where: { $0.resolved == nil }) {
            return StatusAttention(title: L10n.tr("statusBar.see.what.went.wrong"), section: .overview, focus: nil) //TODOLANG
        }
        return nil
    }

    func install() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "Teleharness"
        if item.responds(to: StatusBar.delegateSetter) {
            if let adopted = NSProtocolFromString("NSStatusItemExpandedInterfaceDelegate") {
                class_addProtocol(StatusBar.self, adopted)
            }
            item.perform(StatusBar.delegateSetter, with: self)
            sessions = true
            panel.yieldsPressToSource = false
        } else {
            item.button?.target = self
            item.button?.action = #selector(pressed(_:))
        }
        self.item = item
        HarnessController.shared.harness?.journal.log("app", "menu-bar icon: \(sessions ? "system session" : "classic") handling")
        press = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .leftMouseUp, .rightMouseUp]) { [weak self] event in
            return MainActor.assumeIsolated {
                guard let self, let window = self.item?.button?.window else { return event }
                if event.type == .leftMouseUp || event.type == .rightMouseUp {
                    if self.held {
                        self.held = false
                        self.unwatchRelease()
                        if event.window === window {
                            self.panel.release(at: NSEvent.mouseLocation)
                        }
                    }
                    return event
                }
                guard event.window === window else { return event }
                if event.modifierFlags.contains(.command) {
                    self.panel.close()
                    return event
                }
                if self.sessions {
                    self.awaitSession(right: event.type == .rightMouseDown, pressedAt: ProcessInfo.processInfo.systemUptime, releasedAt: nil)
                    return event
                }
                self.press(at: event.timestamp)
                self.held = self.panel.isOpen
                return nil
            }
        }
        track()
        dictation = DictationController.shared.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async {
                self?.refreshIcon()
            }
        }
        appearance = NSApp.observe(\.effectiveAppearance) { _, _ in
            Task { @MainActor in
                SettingsTheme.updateDockIcon()
            }
        }
    }

    private func track() {
        withObservationTracking {
            refreshIcon()
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.track()
            }
        }
    }

    private func refreshIcon() {
        guard let button = item?.button else { return }
        let controller = HarnessController.shared
        AppPresence.sync(controller)
        let busy = controller.phase == .starting || controller.phase == .provisioning || controller.phase == .installingPlugin
        let moves = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let next = Look(recording: DictationController.shared.isRecording, dimmed: controller.phase != .ready && !busy, badge: StatusBar.attention(controller) != nil, tip: L10n.tr("statusBar.dictator", L10n.argument(controller.phaseTitle)), working: controller.working, moves: moves, update: controller.appUpdateReady?.build) //TODOLANG
        guard next != look else { return }
        let previous = look
        look = next
        if next.recording {
            if moves {
                button.image = StatusIconMotion.empty()
            } else {
                let image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil)
                image?.isTemplate = true
                button.image = image
            }
        } else {
            button.image = AppGlyph.image(dimmed: next.dimmed, badge: next.badge)
        }
        motion.set(!moves ? .still : next.recording ? .recording : next.working ? .working : .still, button)
        if moves, let previous, previous.update == nil, next.update != nil {
            motion.bounce(button)
        }
        button.toolTip = next.tip
        button.setAccessibilityLabel(next.tip)
    }

    private func open(_ section: Section?, _ focus: String? = nil) {
        SettingsWindow.show(section, focus: focus, from: iconFrame)
    }

    static func dismisses(open: Bool, pressedAt: TimeInterval, closedAt: TimeInterval) -> Bool {
        return open || (pressedAt > closedAt - 0.5 && pressedAt < closedAt + 0.1)
    }

    @objc private func pressed(_ sender: Any?) {
        if let event = NSApp.currentEvent, event.window === item?.button?.window, [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp].contains(event.type), ProcessInfo.processInfo.systemUptime - event.timestamp < 0.3 {
            return
        }
        press(at: ProcessInfo.processInfo.systemUptime)
    }

    private func press(at time: TimeInterval) {
        if StatusBar.dismisses(open: panel.isOpen, pressedAt: time, closedAt: panel.closedAt) {
            panel.close()
        } else {
            toggle()
        }
    }

    private func toggle() {
        if panel.isOpen {
            panel.close()
        } else {
            show()
        }
    }

    @discardableResult
    private func show() -> Bool {
        guard !panel.isOpen, let button = item?.button, let anchor = iconFrame else {
            return false
        }
        let controller = HarnessController.shared
        controller.refreshNow()
        SettingsTheme.apply()
        let sessions = self.sessions
        panel.open(under: anchor, source: button.window, controller: controller, navigate: { [weak self] section, focus in
            self?.open(section, focus)
        }, closed: { [weak self, weak button] in
            if sessions {
                self?.endSession()
            } else {
                button?.highlight(false)
            }
        })
        if !sessions {
            button.highlight(true)
        }
        return true
    }

    static let delegateSetter = NSSelectorFromString("setExpandedInterfaceDelegate:")
    static let sessionGetter = NSSelectorFromString("expandedInterfaceSession")
    static let sessionCancel = NSSelectorFromString("cancel")
    static let sessionWait: TimeInterval = 0.2
    static let sessionTick: TimeInterval = 0.1
    static let sessionPatience: TimeInterval = 60

    static func waits(held: Bool, now: TimeInterval, pressedAt: TimeInterval, releasedAt: TimeInterval?) -> Wait {
        if now - pressedAt > sessionPatience {
            return .giveUp
        }
        if held {
            return .again(releasedAt: nil)
        }
        guard let releasedAt else {
            return .again(releasedAt: now)
        }
        return now - releasedAt >= sessionWait ? .decide : .again(releasedAt: releasedAt)
    }
    static let reopenGuard: TimeInterval = 0.3

    static func begins(open: Bool, now: TimeInterval, dismissedAt: TimeInterval, command: Bool) -> Begin {
        if open {
            return .ignore
        }
        if command || (now >= dismissedAt && now - dismissedAt < reopenGuard) {
            return .refuse
        }
        return .show
    }

    static func fallsBack(sessions: Bool, open: Bool, pressedAt: TimeInterval, lastBegan: TimeInterval, closedAt: TimeInterval) -> Bool {
        return sessions && !open && lastBegan < pressedAt - 0.5 && closedAt < pressedAt - 0.5
    }

    private func endSession() {
        guard sessions, let item, item.responds(to: StatusBar.sessionGetter), let current = item.perform(StatusBar.sessionGetter)?.takeUnretainedValue() as? NSObject, current.responds(to: StatusBar.sessionCancel) else { return }
        current.perform(StatusBar.sessionCancel)
    }

    private func cancelSoon() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.panel.isOpen else { return }
            self.endSession()
        }
    }

    private func awaitSession(right: Bool, pressedAt: TimeInterval, releasedAt: TimeInterval?) {
        DispatchQueue.main.asyncAfter(deadline: .now() + StatusBar.sessionTick) { [weak self] in
            guard let self, self.sessions else { return }
            let now = ProcessInfo.processInfo.systemUptime
            switch StatusBar.waits(held: NSEvent.pressedMouseButtons != 0, now: now, pressedAt: pressedAt, releasedAt: releasedAt) {
            case .giveUp:
                return
            case let .again(releasedAt):
                self.awaitSession(right: right, pressedAt: pressedAt, releasedAt: releasedAt)
            case .decide:
                guard StatusBar.fallsBack(sessions: self.sessions, open: self.panel.isOpen, pressedAt: pressedAt, lastBegan: self.lastBegan, closedAt: self.panel.closedAt) else { return }
                if !right {
                    self.leaveSessions()
                }
                self.press(at: now)
            }
        }
    }

    private func leaveSessions() {
        guard sessions, let item else { return }
        sessions = false
        panel.yieldsPressToSource = true
        item.perform(StatusBar.delegateSetter, with: nil)
        item.button?.target = self
        item.button?.action = #selector(pressed(_:))
        HarnessController.shared.harness?.journal.log("app", "menu-bar icon: no system session followed a press, back to classic handling")
    }

    private func watchRelease() {
        guard release == nil else { return }
        release = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.unwatchRelease()
                if self.held {
                    self.held = false
                    self.panel.release(at: NSEvent.mouseLocation)
                }
            }
        }
    }

    private func unwatchRelease() {
        if let release {
            NSEvent.removeMonitor(release)
        }
        release = nil
    }

    @objc(statusItem:didBeginExpandedInterfaceSession:) private func began(_ item: NSStatusItem, session: AnyObject) {
        let now = ProcessInfo.processInfo.systemUptime
        lastBegan = now
        switch StatusBar.begins(open: panel.isOpen, now: now, dismissedAt: panel.dismissedAt, command: NSEvent.modifierFlags.contains(.command)) {
        case .ignore:
            return
        case .refuse:
            cancelSoon()
        case .show:
            guard show() else {
                cancelSoon()
                return
            }
            held = NSEvent.pressedMouseButtons & 1 != 0
            if held {
                watchRelease()
            }
        }
    }

    @objc(statusItemDidEndExpandedInterfaceSession:animated:) private func ended(_ item: NSStatusItem, animated: Bool) {
        panel.close(animated: animated)
    }
}
