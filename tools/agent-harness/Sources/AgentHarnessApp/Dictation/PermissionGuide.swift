import AVFoundation
import AppKit
import CoreImage
import HarnessCore
import QuartzCore
import Speech

enum PermissionGuideTile {
    static let size = NSSize(width: 444, height: 44)

    static func appName(_ bundleURL: URL) -> String {
        return AppName.listed(bundleURL)
    }

    static func icon(_ bundleURL: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: bundleURL.path)
        icon.size = NSSize(width: 32, height: 32)
        return icon
    }

    static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    static func draw(_ bounds: NSRect, icon: NSImage, name: String, dark: Bool) {
        let background = NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8)
        NSColor(white: dark ? 0.18 : 0.89, alpha: 1).setFill()
        background.fill()
        NSColor(white: dark ? 1 : 0, alpha: 0.10).setStroke()
        background.lineWidth = 1
        background.stroke()
        icon.draw(in: NSRect(x: 10, y: 6, width: 32, height: 32))
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor(white: dark ? 0.94 : 0.12, alpha: 1)
        ]
        (name as NSString).draw(at: NSPoint(x: 52, y: 14), withAttributes: attributes)
    }
}

final class PermissionGuideTileView: NSView, NSDraggingSource {
    let bundleURL: URL
    private let icon: NSImage
    private let name: String
    private var mouseDownEvent: NSEvent?

    init(frame: NSRect, bundleURL: URL) {
        self.bundleURL = bundleURL
        icon = PermissionGuideTile.icon(bundleURL)
        name = PermissionGuideTile.appName(bundleURL)
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func draw(_ dirtyRect: NSRect) {
        PermissionGuideTile.draw(bounds, icon: icon, name: name, dark: PermissionGuideTile.isDark(effectiveAppearance))
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = mouseDownEvent else { return }
        let dx = event.locationInWindow.x - down.locationInWindow.x
        let dy = event.locationInWindow.y - down.locationInWindow.y
        guard hypot(dx, dy) >= 3 else { return }
        let item = NSDraggingItem(pasteboardWriter: bundleURL as NSURL)
        let snapshot = NSImage(size: bounds.size)
        if let representation = bitmapImageRepForCachingDisplay(in: bounds) {
            cacheDisplay(in: bounds, to: representation)
            snapshot.addRepresentation(representation)
        }
        item.setDraggingFrame(bounds, contents: snapshot)
        let session = beginDraggingSession(with: [item], event: down, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .none
        mouseDownEvent = nil
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
}

@MainActor
final class PermissionGuide {
    static let shared = PermissionGuide()
    static let width: CGFloat = 480
    static let flightPadding: CGFloat = 40
    static let flightLift: CFTimeInterval = 0.18
    static let flightDuration: CFTimeInterval = 0.62
    static let flightPatience: CFTimeInterval = 4

    private var panel: NSPanel?
    private var timer: Timer?
    private var tile: NSView?
    private var kind: DictationPermissionKind?
    private var sawSettings = false
    private var flightPanel: NSPanel?
    private var flightLayer: CALayer?
    private var flightTimer: Timer?
    private var flightOrigin = NSPoint.zero
    private var flightShownAt: CFTimeInterval = 0
    private var flightStartedAt: CFTimeInterval = 0

    var isShowing: Bool {
        panel != nil
    }

    func show(_ kind: DictationPermissionKind) {
        let click = NSEvent.mouseLocation
        let fly = clickInOurWindow(click) && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        close()
        self.kind = kind
        let bundleURL = Bundle.main.bundleURL.standardizedFileURL
        SystemSettingsOpener.open(kind)
        guard bundleURL.pathExtension.lowercased() == "app" else { return }
        let draggable = DictationPermissions.draggable(kind)
        let size = NSSize(width: Self.width, height: draggable ? 116 : 60)
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(origin: .zero, size: size))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        content.layer?.cornerRadius = 20
        content.layer?.borderWidth = 1
        content.layer?.borderColor = NSColor(white: 0, alpha: 0.10).cgColor
        let text = DictationPermissions.guideText(kind, appName: PermissionGuideTile.appName(bundleURL), osMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
        let label = NSTextField(labelWithString: text)
        label.frame = NSRect(x: 18, y: draggable ? 73 : 18, width: size.width - 36, height: 24)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        content.addSubview(label)
        if draggable {
            let tile = PermissionGuideTileView(frame: NSRect(origin: NSPoint(x: 18, y: 17), size: PermissionGuideTile.size), bundleURL: bundleURL)
            content.addSubview(tile)
            self.tile = tile
        }
        panel.contentView = content
        self.panel = panel
        if draggable && fly, let tile {
            tile.isHidden = true
            panel.alphaValue = 0
            beginFlight(from: click, bundleURL: bundleURL, tileSize: tile.frame.size)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { _ in
            MainActor.assumeIsolated {
                PermissionGuide.shared.updatePosition()
            }
        }
        updatePosition()
    }

    func close() {
        endFlight()
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
        tile = nil
        kind = nil
        sawSettings = false
    }

    private func granted(_ kind: DictationPermissionKind) -> Bool {
        switch kind {
        case .accessibility:
            return AXIsProcessTrusted()
        case .microphone:
            return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .speechRecognition:
            return SFSpeechRecognizer.authorizationStatus() == .authorized
        }
    }

    private func updatePosition() {
        guard let panel, let kind else { return }
        if granted(kind) {
            close()
            return
        }
        guard let quartz = SystemSettingsOpener.settingsFrame() else {
            if sawSettings {
                close()
            }
            return
        }
        sawSettings = true
        let settings = Self.appKitFrame(quartz)
        let size = panel.frame.size
        let screen = NSScreen.screens.first { $0.frame.intersects(settings) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? settings
        let x = min(max(settings.maxX - size.width - 16, visible.minX + 8), visible.maxX - size.width - 8)
        let y = min(max(settings.minY + 16, visible.minY + 8), visible.maxY - size.height - 8)
        panel.setFrameOrigin(NSPoint(x: x, y: y))
        if flightPanel != nil && flightStartedAt == 0 {
            flightStartedAt = CACurrentMediaTime()
        }
        panel.orderFrontRegardless()
    }

    static func appKitFrame(_ frame: CGRect) -> NSRect {
        guard let primary = NSScreen.screens.first else {
            return frame
        }
        return NSRect(x: frame.minX, y: primary.frame.height - frame.minY - frame.height, width: frame.width, height: frame.height)
    }

    private func clickInOurWindow(_ point: NSPoint) -> Bool {
        NSApp.windows.contains { window in
            window.isVisible && window !== panel && window !== flightPanel && window.frame.contains(point)
        }
    }

    private func beginFlight(from origin: NSPoint, bundleURL: URL, tileSize: NSSize) {
        flightOrigin = origin
        flightShownAt = CACurrentMediaTime()
        flightStartedAt = 0
        let icon = PermissionGuideTile.icon(bundleURL)
        let name = PermissionGuideTile.appName(bundleURL)
        let dark = PermissionGuideTile.isDark(NSApp.effectiveAppearance)
        let image = NSImage(size: tileSize, flipped: false) { rect in
            PermissionGuideTile.draw(rect, icon: icon, name: name, dark: dark)
            return true
        }
        let size = NSSize(width: tileSize.width + 2 * Self.flightPadding, height: tileSize.height + 2 * Self.flightPadding)
        let flight = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        flight.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        flight.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        flight.isOpaque = false
        flight.backgroundColor = .clear
        flight.hasShadow = false
        flight.ignoresMouseEvents = true
        flight.hidesOnDeactivate = false
        flight.isReleasedWhenClosed = false
        let host = NSView(frame: NSRect(origin: .zero, size: size))
        host.layer = CALayer()
        host.wantsLayer = true
        host.layerUsesCoreImageFilters = true
        let layer = CALayer()
        layer.bounds = CGRect(origin: .zero, size: tileSize)
        layer.position = CGPoint(x: size.width / 2, y: size.height / 2)
        layer.contents = image
        layer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 12
        layer.shadowOffset = CGSize(width: 0, height: -6)
        if let blur = CIFilter(name: "CIGaussianBlur") {
            blur.name = "blur"
            blur.setValue(0, forKey: kCIInputRadiusKey)
            layer.filters = [blur]
        }
        host.layer?.addSublayer(layer)
        flight.contentView = host
        flightPanel = flight
        flightLayer = layer
        place(origin, scale: 0.7, blur: 4, opacity: 0)
        flight.orderFrontRegardless()
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in
            MainActor.assumeIsolated {
                PermissionGuide.shared.stepFlight()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        flightTimer = timer
    }

    private func place(_ center: NSPoint, scale: CGFloat, blur: CGFloat, opacity: CGFloat) {
        guard let flightPanel, let flightLayer else { return }
        let size = flightPanel.frame.size
        flightPanel.setFrameOrigin(NSPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        flightLayer.transform = CATransform3DMakeScale(scale, scale, 1)
        flightLayer.opacity = Float(opacity)
        flightLayer.setValue(blur, forKeyPath: "filters.blur.inputRadius")
        CATransaction.commit()
    }

    private func stepFlight() {
        let now = CACurrentMediaTime()
        guard flightStartedAt > 0 else {
            if now - flightShownAt > Self.flightPatience {
                endFlight()
                return
            }
            let t = Self.easeOutCubic(Self.clamp((now - flightShownAt) / Self.flightLift))
            place(NSPoint(x: flightOrigin.x, y: flightOrigin.y + 12 * t), scale: 0.7 + 0.1 * t, blur: 4 * (1 - t), opacity: t)
            return
        }
        guard let tile, let panel else {
            endFlight()
            return
        }
        let t = Self.clamp((now - flightStartedAt) / Self.flightDuration)
        let e = Self.easeInOutCubic(t)
        let start = NSPoint(x: flightOrigin.x, y: flightOrigin.y + 12)
        let slot = panel.convertToScreen(tile.convert(tile.bounds, to: nil))
        let end = NSPoint(x: slot.midX, y: slot.midY)
        let distance = hypot(end.x - start.x, end.y - start.y)
        let control = NSPoint(x: (start.x + end.x) / 2, y: max(start.y, end.y) + min(160, distance * 0.25))
        let u = 1 - e
        let point = NSPoint(x: u * u * start.x + 2 * u * e * control.x + e * e * end.x, y: u * u * start.y + 2 * u * e * control.y + e * e * end.y)
        place(point, scale: 0.8 + 0.2 * e, blur: 6 * sin(.pi * e), opacity: 1)
        panel.alphaValue = Self.easeOutCubic(Self.clamp((t - 0.45) / 0.55))
        if t >= 1 {
            endFlight()
        }
    }

    private func endFlight() {
        flightTimer?.invalidate()
        flightTimer = nil
        flightPanel?.orderOut(nil)
        flightPanel = nil
        flightLayer = nil
        tile?.isHidden = false
        panel?.alphaValue = 1
    }

    static func clamp(_ value: CGFloat) -> CGFloat {
        min(max(value, 0), 1)
    }

    static func easeOutCubic(_ t: CGFloat) -> CGFloat {
        1 - pow(1 - t, 3)
    }

    static func easeInOutCubic(_ t: CGFloat) -> CGFloat {
        t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }
}
