import AppKit
import IsolatedXPC
import LocalAuthentication
import MapKit
import PlatformFormulaMac
import PlatformMacSystem
@_exported import PlatformServices

@objc(TGPlatformMac)
public final class MacPlatform: NSObject, PlatformServicing, PlatformServicesProvider {
    private let macWorkspace = MacWorkspace()
    private let feedback = MacFeedback()
    private let macApplication = MacApplication()
    private let isolatedBackend = XPCIsolatedBackend()
    private let isolatedLock = NSLock()
    private var isolatedServices: [String: IsolatedService] = [:]
    public var workspace: PlatformWorkspace { macWorkspace }
    public var accessibility: PlatformAccessibility { macWorkspace }
    public var pasteboard: PlatformPasteboard { MacPasteboard.general }
    public let screens: PlatformScreens = MacScreens()
    public var cursor: PlatformCursor { feedback }
    public var haptics: PlatformHaptics { feedback }
    public var sounds: PlatformSounds { feedback }
    public let notifications: PlatformNotifications = MacNotifications()
    public let filePanels: PlatformFilePanels = MacFilePanels()
    public let sharing: PlatformSharing = MacSharing()
    public let mediaControls: PlatformMediaControls = MacMediaControls()
    public let location: PlatformLocation = MacLocation()
    public let userVerification: PlatformUserVerification = MacUserVerification()
    public var application: PlatformApplication { macApplication }
    public var input: PlatformInput { macApplication }
    public let glass: PlatformGlassFactory = MacGlassFactory()
    public let fonts: PlatformFonts = MacFonts()
    public let formulaFonts: PlatformFormulaFonts = MacFormulaFonts.shared
    public let geocoder: PlatformGeocoder = MacGeocoder()
    public let passkeys: PlatformPasskeys = MacPasskeys()
    public let network: PlatformNetwork = MacNetwork()
    public var biometricsAvailable: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) }
    public let compositor: PlatformCompositor = MacCompositor()

    public func pasteboard(named name: String) -> PlatformPasteboard {
        return MacPasteboard(NSPasteboard(name: NSPasteboard.Name(name)))
    }

    public func isolatedService(_ helper: IsolatedHelper) -> IsolatedService {
        isolatedLock.withLock {
            if let service = isolatedServices[helper.name] { return service }
            let service = IsolatedTransport(helper: helper, backend: isolatedBackend)
            isolatedServices[helper.name] = service
            return service
        }
    }

    private static let distanceFormatter: MKDistanceFormatter = { let formatter = MKDistanceFormatter(); formatter.unitStyle = .full; return formatter }()
    public func distanceString(meters: Double) -> String { MacPlatform.distanceFormatter.string(fromDistance: meters) }

    public static func makePlatformServices() -> PlatformServicing {
        return MacPlatform()
    }

    public static func install() {
        Platform.install(MacPlatform())
    }
}

extension NotificationCenter {
    func observe(_ names: [Notification.Name], _ handler: @escaping () -> Void) -> PlatformObservation {
        let tokens = names.map { addObserver(forName: $0, object: nil, queue: nil) { _ in handler() } }
        return PlatformBlockObservation { tokens.forEach(self.removeObserver) }
    }
}

func nativeHost<T: PlatformHost>(_ host: PlatformHost?) -> T? { host as? T }

public protocol MacSnapshotWindow: PlatformWindow {
    var frame: CGRect { get }
}

extension NSWindow: @retroactive PlatformWindow, MacSnapshotWindow {
    public var visibleScreenFrame: CGRect? { screen?.visibleFrame }
    public var contentHost: PlatformHost? { contentView }
    public var isExposed: Bool { isVisible && occlusionState.contains(.visible) }
    public var isOccluded: Bool { !occlusionState.contains(.visible) }
    public func hasFocus(in host: PlatformHost) -> Bool {
        (firstResponder as? PlatformHost)?.isWithin(host) == true
    }
    public var pointerLocation: CGPoint { mouseLocationOutsideOfEventStream }
    public func host(at point: CGPoint) -> PlatformHost? { contentView?.hitTest(point) }
    @discardableResult public func setCaptureExclusion(_ rect: CGRect?) -> Bool { MacSystem.setCaptureExclusion(rect ?? .null, windowNumber: windowNumber) }
}

public protocol MacSnapshotHost: PlatformHost {
    var layer: CALayer? { get }
    var alphaValue: CGFloat { get set }
    var snapshotScale: CGFloat { get }
    func attachSnapshotLayer(_ layer: CALayer)
    func hideSnapshotChildren()
    func transitionImage(prepareFallback: (() -> Void)?) -> CGImage?
}

extension NSView: @retroactive PlatformHost, MacSnapshotHost {
    public var snapshotScale: CGFloat { window?.backingScaleFactor ?? 2 }
    public func attachSnapshotLayer(_ overlay: CALayer) {
        wantsLayer = true
        layer?.addSublayer(overlay)
    }
    public func hideSnapshotChildren() { subviews.forEach { $0.isHidden = true } }
    public func transitionImage(prepareFallback: (() -> Void)?) -> CGImage? {
        guard !self.bounds.isEmpty else { return nil }
        self.layoutSubtreeIfNeeded()
        self.displayIfNeeded()
        let rect = self.bounds
        var image: CGImage?
        if let window = self.window, let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") {
            typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            let capture = unsafeBitCast(symbol, to: Capture.self)
            let screenRect = window.convertToScreen(self.convert(rect, to: nil))
            let screenHeight = Platform.current.screens.primary?.frame.height ?? screenRect.maxY
            let captureRect = CGRect(x: screenRect.minX, y: screenHeight - screenRect.maxY, width: screenRect.width, height: screenRect.height)
            image = capture(captureRect, CGWindowListOption.optionIncludingWindow.rawValue, CGWindowID(window.windowNumber), CGWindowImageOption.bestResolution.union(.boundsIgnoreFraming).rawValue)?.takeRetainedValue()
        }
        if image == nil {
            prepareFallback?()
            if let bitmap = self.bitmapImageRepForCachingDisplay(in: rect) {
                self.cacheDisplay(in: rect, to: bitmap)
                if let context = NSGraphicsContext(bitmapImageRep: bitmap) {
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = context
                    var stack = [self]
                    while let view = stack.popLast() {
                        guard !view.isHidden else { continue }
                        let children = view.subviews
                        if let root = view.layer {
                            let childLayers = Set(children.compactMap { $0.layer.map(ObjectIdentifier.init) })
                            func drawContents(_ layer: CALayer) {
                                guard !layer.isHidden, layer.opacity > 0 else { return }
                                if let contents = layer.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID {
                                    let frame = layer.convert(layer.bounds, to: root)
                                    let target = self.convert(frame, from: view)
                                    NSImage(cgImage: contents as! CGImage, size: frame.size).draw(in: target, from: .zero, operation: .sourceOver, fraction: CGFloat(layer.opacity), respectFlipped: true, hints: nil)
                                }
                                for child in layer.sublayers ?? [] where !childLayers.contains(ObjectIdentifier(child)) {
                                    drawContents(child)
                                }
                            }
                            drawContents(root)
                        }
                        stack.append(contentsOf: children.reversed())
                    }
                    NSGraphicsContext.restoreGraphicsState()
                }
                image = bitmap.cgImage
            }
        }
        guard let image, let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let corner = (layer?.cornerRadius ?? 0) * CGFloat(image.width) / rect.width
        context.addPath(CGPath(roundedRect: bounds, cornerWidth: corner, cornerHeight: corner, transform: nil))
        context.clip()
        context.draw(image, in: bounds)
        return context.makeImage()
    }

    public var hostWindow: PlatformWindow? { window }
    public func deliver(_ event: PlatformInputEvent) {
        guard let event = event as? NSEvent else { return }
        switch event.type {
        case .leftMouseDown: mouseDown(with: event)
        case .leftMouseDragged: mouseDragged(with: event)
        case .leftMouseUp: mouseUp(with: event)
        case .scrollWheel: scrollWheel(with: event)
        case .pressure: pressureChange(with: event)
        case .magnify: magnify(with: event)
        case .smartMagnify: smartMagnify(with: event)
        default: break
        }
    }
    public var exposedBounds: CGRect { visibleRect }
    public var isConcealed: Bool { isHiddenOrHasHiddenAncestor }
    public func isWithin(_ ancestor: PlatformHost) -> Bool { nativeHost(ancestor).map(isDescendant(of:)) ?? false }
    public var parentHost: PlatformHost? { superview }
    public func point(_ point: CGPoint, toHost target: PlatformHost?) -> CGPoint { convert(point, to: nativeHost(target)) }
    public func point(_ point: CGPoint, fromHost source: PlatformHost?) -> CGPoint { convert(point, from: nativeHost(source)) }
    public func rect(_ rect: CGRect, toHost target: PlatformHost?) -> CGRect { convert(rect, to: nativeHost(target)) }
    public func rect(_ rect: CGRect, fromHost source: PlatformHost?) -> CGRect { convert(rect, from: nativeHost(source)) }
    public func attachSlot(_ slot: PlatformHost, below sibling: PlatformHost?) {
        if let sibling { nativeHost(slot).map { addSubview($0, positioned: .below, relativeTo: nativeHost(sibling)) } }
        else { nativeHost(slot).map(addSubview) }
    }
}

public extension NSEdgeInsets {
    init(left: CGFloat = 0, right: CGFloat = 0, top: CGFloat = 0, bottom: CGFloat = 0) {
        self.init(top: top, left: left, bottom: bottom, right: right)
    }
}
