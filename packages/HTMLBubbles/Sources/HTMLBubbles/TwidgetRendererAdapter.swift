import Cocoa
import TGUIKit
import Localization
import WidgetRenderXPC
import WidgetSandbox
import LoomCore

public enum TwidgetRemoteRendering {
    #if DEBUG
    public static var inProcessFactory: ((_ theme: String, _ width: CGFloat) -> Renderer)?
    #endif

    static var inProcess: ((_ theme: String, _ width: CGFloat) -> Renderer)? {
        #if DEBUG
        return inProcessFactory
        #else
        return nil
        #endif
    }

    public static var isAvailable: Bool {
        return RemoteWidgetRenderer.isAvailable
    }

    static var canMake: Bool {
        return isAvailable && Thread.isMainThread && !inServiceBackoff
    }

    public static let serviceStateChanged = Notification.Name("TwidgetRemoteRendering.serviceStateChanged")
    static let serviceBackoffStart: TimeInterval = 10
    static let serviceBackoffLimit: TimeInterval = 300
    static let serviceQuietReset: TimeInterval = 600
    private(set) static var serviceBackoffUntil: CFTimeInterval = 0
    private(set) static var serviceBackoff: TimeInterval = 0
    private static var lastServiceTrip: CFTimeInterval = -.infinity

    static var inServiceBackoff: Bool {
        return CACurrentMediaTime() < serviceBackoffUntil
    }

    static let breakerInstalled: Void = {
        MainTimeMeter.onServiceTrip = {
            serviceTripped()
        }
    }()

    #if DEBUG
    static func resetServiceBackoffForTests() {
        serviceBackoffUntil = 0
        serviceBackoff = 0
        lastServiceTrip = -.infinity
    }
    #endif

    static func serviceTripped(now: CFTimeInterval = CACurrentMediaTime()) {
        assert(Thread.isMainThread)
        if now - lastServiceTrip > serviceQuietReset {
            serviceBackoff = 0
        }
        serviceBackoff = serviceBackoff == 0 ? serviceBackoffStart : min(serviceBackoff * 2, serviceBackoffLimit)
        lastServiceTrip = now
        serviceBackoffUntil = now + serviceBackoff
        RemoteWidgetRenderer.dropWarmConnection()
        EnginePool.shared.drain()
        ValidatorPool.shared.drain()
        NotificationCenter.default.post(name: serviceStateChanged, object: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + serviceBackoff + 0.05) {
            guard !inServiceBackoff else {
                return
            }
            NotificationCenter.default.post(name: serviceStateChanged, object: nil)
            WidgetFeed.shared.setNeedsUpdate()
        }
    }

    static func make(theme: String, width: CGFloat) -> Renderer? {
        guard canMake else {
            return nil
        }
        let renderer = RemoteWidgetRenderer(theme: theme, width: width, selectsTextByDefault: true)
        renderer?.colorMatrix = presentation.contentFilter.flatMatrix
        return renderer
    }

    static let retryDelay: TimeInterval = 2

    public static var iconResolver: WidgetAssetResolver = { _ in nil }
}

final class TwidgetUnavailableRenderer: NSObject, Renderer, ParsedMessageRenderer, TwidgetRendering {
    static let height: CGFloat = 60

    var onMessage: ((String) -> Void)?
    var onParsedMessage: ((_ message: [String: Any], _ encoded: [String: String]) -> Void)?
    var onDiag: ((String, String) -> Void)?
    var preparesOffscreen = false
    var keepsTilesWhileHidden = false
    var colorMatrix: [Double]?
    var resizeAnchor: WidgetResizeAnchor?
    var selectedText: String? { return nil }
    var onTextSelectionChange: ((Bool) -> Void)?
    var textSelectionColor: NSColor = .clear
    var stats: (frames: Int, update: Double, draw: Double, composited: Int) { return (0, 0, 0, 0) }

    private let label: NSTextField
    private let container: NSView
    private var destroyed = false

    init(width: CGFloat) {
        container = NSView(frame: NSRect(x: 0, y: 0, width: max(width, 1), height: TwidgetUnavailableRenderer.height))
        label = NSTextField(labelWithString: L.htmlWidget.storeWidgetUnavailable)
        super.init()
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.font = .normal(13)
        label.textColor = .secondaryLabelColor
        label.autoresizingMask = [.width, .minYMargin, .maxYMargin]
        let height = label.intrinsicContentSize.height
        label.frame = NSRect(x: 8, y: floor((container.bounds.height - height) / 2), width: max(container.bounds.width - 16, 1), height: height)
        container.addSubview(label)
    }

    var view: NSView {
        return container
    }

    func load() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.destroyed else {
                return
            }
            self.deliver(["type": "ready"])
            self.deliver(["type": "size", "height": Int(TwidgetUnavailableRenderer.height), "painted": true])
        }
    }

    func send(_ json: String) {
        let maximumBytes = 64 * 1024
        guard !destroyed, json.utf8.count <= maximumBytes,
              case let .record(message)? = LoomJSON.decodeUTF8(Data(json.utf8), maxBytes: maximumBytes, maxNodes: 8_192),
              message["type"]?.asString == "query", case let .int(id)? = message["qid"] else {
            return
        }
        deliver(["type": "result", "qid": id, "result": NSNull()], encoded: ["result": "null"])
    }

    private func deliver(_ message: [String: Any], encoded: [String: String] = [:]) {
        onParsedMessage?(message, encoded)
    }

    func setTheme(_ theme: String) {}

    func evaluate(_ script: String, completion: @escaping (String?) -> Void) {
        completion(nil)
    }

    func destroy() {
        destroyed = true
        onMessage = nil
        onParsedMessage = nil
        onDiag = nil
    }

    func setVisible(_ visible: Bool) {}

    func clearTextSelection() {}

    func containsHorizontalScrollRegion(at point: CGPoint) -> Bool {
        return false
    }

    func captureSnapshot() -> (snapshot: AnyObject, bytes: Int)? {
        return nil
    }
}

protocol TwidgetRendering: AnyObject {
    var view: NSView { get }
    var preparesOffscreen: Bool { get set }
    var keepsTilesWhileHidden: Bool { get set }
    var resizeAnchor: WidgetResizeAnchor? { get set }
    var selectedText: String? { get }
    var onTextSelectionChange: ((Bool) -> Void)? { get set }
    var textSelectionColor: NSColor { get set }
    var colorMatrix: [Double]? { get set }
    var stats: (frames: Int, update: Double, draw: Double, composited: Int) { get }
    func setVisible(_ visible: Bool)
    func clearTextSelection()
    func containsHorizontalScrollRegion(at point: CGPoint) -> Bool
    func captureSnapshot() -> (snapshot: AnyObject, bytes: Int)?
}

extension RemoteWidgetRenderer: TwidgetRendering {
    var stats: (frames: Int, update: Double, draw: Double, composited: Int) {
        return (framesShown, 0, 0, 0)
    }

    func captureSnapshot() -> (snapshot: AnyObject, bytes: Int)? {
        return snapshot().flatMap { HTMLTwidgetSnapshot.capture($0) }
    }
}

extension TwidgetRemoteRendering {
    static func prewarm(width: CGFloat) {
        guard canMake, inProcess == nil else {
            return
        }
        RemoteWidgetRenderer.prewarm(width: width)
    }
}

enum TwidgetRemotePrepare {
    private final class Weak {
        weak var state: HTMLBubbleState?

        init(_ state: HTMLBubbleState) {
            self.state = state
        }
    }

    static let limit = 6
    private static var pending: [(state: Weak, appearance: HTMLBubbleAppearance, width: CGFloat)] = []
    private static var prepared: [Weak] = []
    private static var draining = false

    static func enqueue(_ state: HTMLBubbleState, appearance: HTMLBubbleAppearance, width: CGFloat) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak state] in
                if let state = state {
                    enqueue(state, appearance: appearance, width: width)
                }
            }
            return
        }
        TwidgetRemoteRendering.prewarm(width: width)
        pending.removeAll { $0.state.state == nil || $0.state.state === state }
        pending.append((Weak(state), appearance, width))
        drain()
    }

    private static func drain() {
        guard !draining else {
            return
        }
        draining = true
        DispatchQueue.main.async {
            draining = false
            guard !pending.isEmpty else {
                return
            }
            let next = pending.removeFirst()
            if let state = next.state.state, state.prepareRemoteTwidget(appearance: next.appearance, width: next.width) {
                track(state)
            }
            if !pending.isEmpty {
                drain()
            }
        }
    }

    private static func track(_ state: HTMLBubbleState) {
        prepared.removeAll { $0.state == nil || $0.state === state }
        prepared.append(Weak(state))
        while prepared.count > limit {
            prepared.removeFirst().state?.dropRemotePrepared()
        }
    }

    static func forget(_ state: HTMLBubbleState) {
        guard Thread.isMainThread else {
            return
        }
        prepared.removeAll { $0.state == nil || $0.state === state }
    }
}
