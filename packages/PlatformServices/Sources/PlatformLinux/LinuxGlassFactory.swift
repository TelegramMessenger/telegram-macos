import Foundation
import PlatformServices

public enum LinuxGlassMode: Equatable { case opaque, blur, glass }

public protocol LinuxGlassHost: AnyObject {
    func makeSurface(_ style: PlatformGlassStyle, mode: LinuxGlassMode) -> PlatformGlassSurface?
    func makeGroup(flipped: Bool, spacing: CGFloat, mode: LinuxGlassMode) -> PlatformGlassGroup?
    func whenIdle(_ work: @escaping () -> Void)
}

public final class LinuxGlassFactory: PlatformGlassFactory {
    private enum Request: Equatable {
        case surface(PlatformGlassStyle)
        case group(Bool, CGFloat)
    }

    private let host: LinuxGlassHost
    private let center: NotificationCenter
    private var capability: LinuxGlassMode
    private var prefersGlass = true
    private var prefersBlur = true
    private var recording: [Request]?
    private var prepared: [(Request, AnyObject)] = []
    private var pending: [Request] = []
    private var scheduled = false
    private var generation = UUID()

    public init(host: LinuxGlassHost, capability: LinuxGlassMode, center: NotificationCenter = .default) {
        self.host = host
        self.capability = capability
        self.center = center
    }

    public var available: Bool { capability == .glass }
    public var enabled: Bool {
        get { available && prefersGlass }
        set {
            guard prefersGlass != newValue else { return }
            prefersGlass = newValue
            if available { invalidate() }
        }
    }
    public var blurEnabled: Bool {
        get { capability != .opaque && prefersBlur }
        set {
            guard prefersBlur != newValue else { return }
            prefersBlur = newValue
            if capability != .opaque { invalidate() }
        }
    }

    public func updateCapability(_ value: LinuxGlassMode) {
        guard capability != value else { return }
        let previous = (available, enabled, blurEnabled)
        capability = value
        invalidate(notify: previous != (available, enabled, blurEnabled))
    }

    private func invalidate(notify: Bool = true) {
        generation = UUID()
        recording = nil
        pending.removeAll()
        prepared.removeAll()
        if notify { center.post(name: systemLiquidGlassDidChange, object: nil) }
    }

    private func create(_ request: Request) -> AnyObject? {
        let fallback: LinuxGlassMode = blurEnabled ? .blur : .opaque
        switch request {
        case let .surface(style):
            let mode: LinuxGlassMode = enabled && !style.forceBlur ? .glass : fallback
            return host.makeSurface(style, mode: mode)
        case let .group(flipped, spacing):
            return host.makeGroup(flipped: flipped, spacing: spacing, mode: enabled ? .glass : fallback)
        }
    }

    public func makeSurface(_ style: PlatformGlassStyle) -> PlatformGlassSurface? {
        guard style.cornerRadius.isFinite, style.cornerRadius >= 0, (0...1).contains(style.tintAlpha) else { return nil }
        return take(.surface(style)) as? PlatformGlassSurface
    }

    public func makeGroup(flipped: Bool, spacing: CGFloat) -> PlatformGlassGroup? {
        guard spacing.isFinite else { return nil }
        return take(.group(flipped, spacing)) as? PlatformGlassGroup
    }

    private func take(_ request: Request) -> AnyObject? {
        let current = generation
        let result: AnyObject?
        if let index = prepared.firstIndex(where: { $0.0 == request }) {
            result = prepared.remove(at: index).1
        } else {
            result = create(request)
        }
        guard generation == current else { return nil }
        if result != nil, let count = recording?.count, count < 24 { recording?.append(request) }
        return result
    }

    public func beginRecording() {
        generation = UUID()
        pending.removeAll()
        recording = []
    }

    public func endRecording() {
        guard var missing = recording else { return }
        recording = nil
        prepared.removeAll { request, _ in
            guard let index = missing.firstIndex(of: request) else { return true }
            missing.remove(at: index)
            return false
        }
        pending = missing
        schedule()
    }

    private func schedule() {
        guard !scheduled, !pending.isEmpty else { return }
        scheduled = true
        host.whenIdle { [weak self] in
            guard let self else { return }
            for _ in 0..<4 {
                guard !self.pending.isEmpty else { break }
                let request = self.pending.removeFirst()
                let current = self.generation
                if let object = self.create(request), self.generation == current {
                    self.prepared.append((request, object))
                }
            }
            self.scheduled = false
            self.schedule()
        }
    }
}
