import PlatformServices
import QuartzCore

final class MacGlassFactory: PlatformGlassFactory {
    let available: Bool = {
        #if arch(arm64)
        if #available(macOS 26, *) { return true }
        #endif
        return false
    }()
    private var active = true
    var enabled: Bool {
        get { available && active }
        set {
            guard available, newValue != active else { return }
            active = newValue
            invalidate()
            NotificationCenter.default.post(name: systemLiquidGlassDidChange, object: nil)
        }
    }
    var blurEnabled = true {
        didSet {
            if oldValue != blurEnabled { invalidate() }
        }
    }

    private enum Request: Equatable {
        case surface(PlatformGlassStyle)
        case group(Bool, CGFloat)
    }

    private let maximum = 24
    private var templates: [(Request, AnyObject)] = []
    private var recording: [Request]?
    private var wanted: [Request] = []
    private var refill: Timer?

    private func invalidate() {
        templates.removeAll()
        wanted.removeAll()
        refill?.invalidate()
        refill = nil
    }

    private func create(_ request: Request) -> AnyObject {
        switch request {
        case let .surface(style): return MacGlassSurface(style: style, factory: self)
        case let .group(flipped, spacing): return MacGlassGroup(frame: .zero, flipped: flipped, spacing: spacing, enabled: enabled)
        }
    }

    private func take(_ request: Request) -> AnyObject {
        if let count = recording?.count, count < maximum { recording?.append(request) }
        if let index = templates.firstIndex(where: { $0.0 == request }) {
            return templates.remove(at: index).1
        }
        return create(request)
    }

    func makeSurface(_ style: PlatformGlassStyle) -> PlatformGlassSurface? {
        take(.surface(style)) as? PlatformGlassSurface
    }

    func makeGroup(flipped: Bool, spacing: CGFloat) -> PlatformGlassGroup? {
        take(.group(flipped, spacing)) as? PlatformGlassGroup
    }

    func makeLens(map: AnyObject, mask: AnyObject, blur: CGFloat) -> PlatformGlassLens? {
        guard let map = map as? CALayer, let mask = mask as? CALayer else { return nil }
        return MacGlassLens(map: map, mask: mask, blur: blur)
    }

    func beginRecording() { recording = [] }

    func endRecording() {
        guard let recording else { return }
        self.recording = nil
        wanted = recording
        var needed = recording
        templates.removeAll { template in
            guard let index = needed.firstIndex(of: template.0) else { return true }
            needed.remove(at: index)
            return false
        }
        scheduleRefill()
    }

    private func scheduleRefill(after delay: TimeInterval = 0.3) {
        guard refill == nil, templates.count < wanted.count else { return }
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.refill = nil
            guard self.recording == nil else { return }
            guard Platform.current.input.pressedMouseButtons == 0 else { return self.scheduleRefill() }
            var missing = self.wanted
            for (request, _) in self.templates {
                if let index = missing.firstIndex(of: request) { missing.remove(at: index) }
            }
            for request in missing.prefix(4) {
                self.templates.append((request, self.create(request)))
            }
            self.scheduleRefill(after: 0.05)
        }
        RunLoop.main.add(timer, forMode: .default)
        refill = timer
    }
}
