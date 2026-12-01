import HarnessCore
import SwiftUI
import Virtualization

struct DesktopView: View {
    var controller: HarnessController
    @State private var controlling = false

    var body: some View {
        installed
    }

    private var installed: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if controller.displayMachine != nil {
                    Pill(text: controlling ? L10n.tr("desktopView.you.re.in.control") : L10n.tr("desktopView.watching"), color: controlling ? Palette.amber : Palette.mint)
                }
                Text(controlling ? L10n.tr("desktopView.your.clicks.and.typing.go.to.the.vm") : L10n.tr("desktopView.see.what.the.agent.does.on.its.desktop"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                Toggle(L10n.tr("desktopView.take.over"), isOn: $controlling)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(controller.displayMachine == nil || controller.desktopDetached)
                Button {
                    controlling = false
                    showDetached()
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.borderless)
                .help(L10n.tr("desktopView.full.screen"))
                .disabled(controller.displayMachine == nil)
            }
            if controller.desktopDetached {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black)
                    VStack(spacing: 10) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 34, weight: .light)).foregroundStyle(.white.opacity(0.5))
                        Text(L10n.tr("desktopView.the.desktop.is.open.in.full.screen")).font(.callout).foregroundStyle(.white.opacity(0.7))
                        Button(L10n.tr("desktopView.show.it")) { showDetached() }
                    }
                }
                .aspectRatio(CGFloat(HarnessPlugins.desktopWidth) / CGFloat(HarnessPlugins.desktopHeight), contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                DesktopScreen(controller: controller, controlling: $controlling, cornerRadius: 12)
                    .aspectRatio(CGFloat(HarnessPlugins.desktopWidth) / CGFloat(HarnessPlugins.desktopHeight), contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
    }

    private func showDetached() {
        controller.desktopDetached = true
        DispatchQueue.main.async {
            DesktopWindowHost.show()
        }
    }
}

struct DesktopScreen: View {
    var controller: HarnessController
    @Binding var controlling: Bool
    let cornerRadius: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(Color.black)
            if let machine = controller.displayMachine {
                VMDisplay(machine: machine, controlling: $controlling)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                if !controlling {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { controlling = true }
                        .help(L10n.tr("desktopView.double.click.or.turn.on.take.over.to"))
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "display").font(.system(size: 40, weight: .light)).foregroundStyle(.white.opacity(0.5))
                    Text(controller.isRunning ? L10n.tr("desktopView.the.desktop.appears.once.the.vm.restarts.with") : L10n.tr("desktopView.start.the.agent.to.see.its.desktop"))
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.7))
                    if !controller.isRunning && controller.canStart {
                        Button(L10n.tr("desktopView.start")) { controller.start() }.buttonStyle(.borderedProminent).tint(Palette.accent)
                    } else if controller.isRunning {
                        Button(L10n.tr("desktopView.restart.vm")) { controller.ensureRunning(restart: true) }
                    }
                }
            }
        }
        .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(controlling ? Palette.amber : Color.clear, lineWidth: 2))
    }
}

struct DesktopWindow: View {
    static let id = "desktop"

    var controller: HarnessController
    @State private var controlling = false
    @State private var hovering = false
    @State private var window: NSWindow?
    @State private var fullScreen = false
    @State private var enteredFullScreenOnce = false
    @State private var escapeMonitor: Any?

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            DesktopScreen(controller: controller, controlling: $controlling, cornerRadius: 0)
                .aspectRatio(CGFloat(HarnessPlugins.desktopWidth) / CGFloat(HarnessPlugins.desktopHeight), contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
            if hovering || !controlling {
                HStack(spacing: 12) {
                    Pill(text: controlling ? L10n.tr("desktopView.you.re.in.control") : L10n.tr("desktopView.watching"), color: controlling ? Palette.amber : Palette.mint)
                    Toggle(L10n.tr("desktopView.take.over"), isOn: $controlling)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .disabled(controller.displayMachine == nil)
                    if controlling {
                        Text(L10n.tr("desktopView.releases"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button(fullScreen ? L10n.tr("desktopView.exit.full.screen") : L10n.tr("desktopView.full.screen")) { toggleFullScreen() }
                        .help(fullScreen ? L10n.tr("desktopView.show.the.desktop.in.a.window.esc") : L10n.tr("desktopView.fill.the.screen.with.the.desktop"))
                    Button(L10n.tr("desktopView.close.desktop")) {
                        controlling = false
                        window?.close()
                    }
                    .help(L10n.tr("desktopView.close.this.window.the.vm.keeps.running.and"))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .padding(.top, fullScreen ? 48 : 12)
                .transition(.opacity)
            }
        }
        .onContinuousHover { phase in
            guard controlling else { return }
            if case let .active(point) = phase {
                withAnimation(.easeOut(duration: 0.15)) { hovering = point.y < (fullScreen ? 110 : 70) }
            } else {
                withAnimation(.easeOut(duration: 0.15)) { hovering = false }
            }
        }
        .background(WindowAccessor { found in
            guard window !== found else { return }
            window = found
            found.backgroundColor = .black
            found.collectionBehavior.insert(.fullScreenPrimary)
            found.contentAspectRatio = NSSize(width: HarnessPlugins.desktopWidth, height: HarnessPlugins.desktopHeight)
            fullScreen = found.styleMask.contains(.fullScreen)
            if !enteredFullScreenOnce {
                enteredFullScreenOnce = true
                enterFullScreen(found)
            }
        })
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { note in
            if (note.object as? NSWindow) === window {
                fullScreen = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
            guard let window, (note.object as? NSWindow) === window else {
                return
            }
            fullScreen = false
            showWindowed(window)
            DesktopCursor.reveal()
        }
        .onChange(of: controlling) { _, value in
            if value {
                window?.makeKeyAndOrderFront(nil)
            } else {
                DesktopCursor.reveal()
            }
        }
        .onAppear {
            controller.desktopDetached = true
            installEscapeMonitor()
        }
        .onDisappear {
            controlling = false
            enteredFullScreenOnce = false
            removeEscapeMonitor()
            DesktopCursor.reveal()
            DispatchQueue.main.async {
                controller.desktopDetached = false
            }
        }
    }

    private func toggleFullScreen() {
        guard let window else {
            return
        }
        window.makeKeyAndOrderFront(nil)
        window.toggleFullScreen(nil)
    }

    private func installEscapeMonitor() {
        guard escapeMonitor == nil else {
            return
        }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53, let window, event.window === window, window.styleMask.contains(.fullScreen), !controlling else {
                return event
            }
            window.toggleFullScreen(nil)
            return nil
        }
    }

    private func removeEscapeMonitor() {
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
        }
        escapeMonitor = nil
    }

    private func enterFullScreen(_ window: NSWindow, attempt: Int = 0) {
        guard !window.styleMask.contains(.fullScreen) else {
            return
        }
        guard window.isVisible, window.screen != nil else {
            if attempt < 20 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    enterFullScreen(window, attempt: attempt + 1)
                }
            }
            return
        }
        window.toggleFullScreen(nil)
    }

    private func showWindowed(_ window: NSWindow) {
        guard let visible = (window.screen ?? NSScreen.main)?.visibleFrame else {
            return
        }
        let ratio = CGFloat(HarnessPlugins.desktopWidth) / CGFloat(HarnessPlugins.desktopHeight)
        var width = (visible.width * 0.72).rounded()
        var height = (width / ratio).rounded()
        if height > visible.height * 0.8 {
            height = (visible.height * 0.8).rounded()
            width = (height * ratio).rounded()
        }
        let frame = NSRect(x: (visible.midX - width / 2).rounded(), y: (visible.midY - height / 2).rounded(), width: width, height: height)
        window.setFrame(frame, display: true, animate: false)
    }
}

final class WindowAccessorView: NSView {
    var found: ((NSWindow) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            found?(window)
        }
    }
}

struct WindowAccessor: NSViewRepresentable {
    let found: (NSWindow) -> Void

    func makeNSView(context: Context) -> WindowAccessorView {
        let view = WindowAccessorView()
        view.found = found
        return view
    }

    func updateNSView(_ view: WindowAccessorView, context: Context) {
        view.found = found
    }
}

struct VMDisplay: NSViewRepresentable {
    let machine: VZVirtualMachine
    @Binding var controlling: Bool

    func makeNSView(context: Context) -> DesktopMachineView {
        let view = DesktopMachineView()
        view.virtualMachine = machine
        view.automaticallyReconfiguresDisplay = false
        return view
    }

    static func dismantleNSView(_ view: DesktopMachineView, coordinator: ()) {
        view.release()
        view.virtualMachine = nil
    }

    func updateNSView(_ view: DesktopMachineView, context: Context) {
        if view.virtualMachine !== machine {
            view.virtualMachine = machine
        }
        let binding = $controlling
        view.onRelease = { binding.wrappedValue = false }
        view.onTakeOver = { binding.wrappedValue = true }
        view.setControlling(controlling)
        view.capturesSystemKeys = controlling
        if controlling {
            view.window?.makeFirstResponder(view)
        } else if view.window?.firstResponder === view {
            view.window?.makeFirstResponder(nil)
        }
        DictationDesktopFocus.shared.refresh()
    }
}

final class DesktopMachineView: VZVirtualMachineView {
    var onRelease: (() -> Void)?
    var onTakeOver: (() -> Void)?
    var passive = false
    private var gate = DesktopPointerGate()

    override var acceptsFirstResponder: Bool { passive ? false : super.acceptsFirstResponder }

    override var canBecomeKeyView: Bool { passive ? false : super.canBecomeKeyView }

    override func keyDown(with event: NSEvent) {
        if passive {
            nextResponder?.keyDown(with: event)
        } else {
            super.keyDown(with: event)
        }
    }

    override func keyUp(with event: NSEvent) {
        if passive {
            nextResponder?.keyUp(with: event)
        } else {
            super.keyUp(with: event)
        }
    }

    func setControlling(_ value: Bool) {
        forward(gate.setControlling(value), event: nil)
    }

    func release() {
        forward(gate.detach(), event: nil)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window {
            forward(gate.detach(), event: nil)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func mouseEntered(with event: NSEvent) {
        forward(gate.mouseEntered(), event: event)
    }

    override func mouseExited(with event: NSEvent) {
        forward(gate.mouseExited(), event: event)
        if !gate.forwarded {
            DesktopCursor.reveal()
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        if gate.forwarded {
            super.cursorUpdate(with: event)
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        if gate.passesEvents { super.mouseMoved(with: event) }
    }

    override func mouseDown(with event: NSEvent) {
        if gate.passesEvents {
            super.mouseDown(with: event)
        } else if event.clickCount == 2 {
            onTakeOver?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if gate.passesEvents { super.mouseDragged(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        if gate.passesEvents { super.mouseUp(with: event) }
    }

    override func rightMouseDown(with event: NSEvent) {
        if gate.passesEvents { super.rightMouseDown(with: event) }
    }

    override func rightMouseDragged(with event: NSEvent) {
        if gate.passesEvents { super.rightMouseDragged(with: event) }
    }

    override func rightMouseUp(with event: NSEvent) {
        if gate.passesEvents { super.rightMouseUp(with: event) }
    }

    override func otherMouseDown(with event: NSEvent) {
        if gate.passesEvents { super.otherMouseDown(with: event) }
    }

    override func otherMouseDragged(with event: NSEvent) {
        if gate.passesEvents { super.otherMouseDragged(with: event) }
    }

    override func otherMouseUp(with event: NSEvent) {
        if gate.passesEvents { super.otherMouseUp(with: event) }
    }

    override func scrollWheel(with event: NSEvent) {
        if gate.passesEvents {
            super.scrollWheel(with: event)
        } else {
            nextResponder?.scrollWheel(with: event)
        }
    }

    override func flagsChanged(with event: NSEvent) {
        if passive {
            nextResponder?.flagsChanged(with: event)
            return
        }
        if gate.passesEvents, DesktopReleaseKeys.releases(event.modifierFlags.rawValue) {
            onRelease?()
            return
        }
        super.flagsChanged(with: event)
    }

    private func forward(_ forward: DesktopPointerGate.Forward?, event: NSEvent?) {
        guard let forward else {
            return
        }
        switch forward {
        case .enter:
            if let event = event ?? synthesized(.mouseEntered) {
                super.mouseEntered(with: event)
            }
        case .exit:
            if let event = event ?? synthesized(.mouseExited) {
                super.mouseExited(with: event)
            }
            DesktopCursor.reveal()
        }
    }

    private func synthesized(_ type: NSEvent.EventType) -> NSEvent? {
        NSEvent.enterExitEvent(with: type, location: window?.mouseLocationOutsideOfEventStream ?? .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window?.windowNumber ?? 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)
    }
}

enum DesktopCursor {
    static let unhideSteps = 4

    static func reveal() {
        CGAssociateMouseAndMouseCursorPosition(1)
        NSCursor.setHiddenUntilMouseMoves(false)
        for _ in 0..<DesktopCursor.unhideSteps {
            NSCursor.unhide()
        }
    }
}
