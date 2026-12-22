import Foundation
import PlatformServices

public enum LinuxBackdropEffect: Equatable {
    case none
    case blur
    case tintedBlur
}

public struct LinuxGlassDescriptor: Equatable {
    public let effect: LinuxBackdropEffect
    public let cornerRadius: Double
    public let hasShadow: Bool
    public let hasBorder: Bool
    public let tintAlpha: Double
    public let dark: Bool
    public let darkBorder: Bool
    public let forceAppearance: PlatformGlassAppearance?

    public init(_ style: PlatformGlassStyle, blurEnabled: Bool) {
        let wantsBlur = blurEnabled || style.forceBlur
        if wantsBlur {
            self.effect = style.customTint != nil || style.tintAlpha > 0 ? .tintedBlur : .blur
        } else {
            self.effect = .none
        }
        let radius = Double(style.cornerRadius)
        self.cornerRadius = radius.isFinite ? max(0, radius) : 0
        self.hasShadow = style.hasShadow
        self.hasBorder = style.hasBorder
        let alpha = Double(style.tintAlpha)
        self.tintAlpha = alpha.isFinite ? min(1, max(0, alpha)) : 0
        self.dark = style.dark
        self.darkBorder = style.darkBorder
        self.forceAppearance = style.forceAppearance
    }
}

public protocol LinuxGlassSurfaceHandle: AnyObject {
    var cornerRadius: CGFloat { get set }
    func stopAnimations()
}

public protocol LinuxGlassGroupHandle: AnyObject {
    var mergesGhosts: Bool { get }
}

public protocol LinuxGlassHost: AnyObject {
    var isAvailable: Bool { get }
    func makeSurface(_ descriptor: LinuxGlassDescriptor) -> LinuxGlassSurfaceHandle?
    func makeGroup(flipped: Bool, spacing: Double) -> LinuxGlassGroupHandle?
    func setRecording(_ active: Bool)
}

public final class LinuxGlassSurface: PlatformGlassSurface {
    private let handle: LinuxGlassSurfaceHandle
    private var storedCornerRadius: CGFloat

    public init(_ handle: LinuxGlassSurfaceHandle, initialCornerRadius: CGFloat) {
        self.handle = handle
        self.storedCornerRadius = initialCornerRadius.isFinite ? max(0, initialCornerRadius) : 0
    }

    public var cornerRadius: CGFloat {
        get { storedCornerRadius }
        set {
            let clamped = newValue.isFinite ? max(0, newValue) : 0
            guard clamped != storedCornerRadius else { return }
            storedCornerRadius = clamped
            handle.cornerRadius = clamped
        }
    }

    public func stopAnimations() {
        handle.stopAnimations()
    }
}

public final class LinuxGlassGroup: PlatformGlassGroup {
    private let handle: LinuxGlassGroupHandle

    public init(_ handle: LinuxGlassGroupHandle) {
        self.handle = handle
    }

    public var mergesGhosts: Bool {
        handle.mergesGhosts
    }
}

public final class LinuxGlassFactory: PlatformGlassFactory {
    private let host: LinuxGlassHost
    private let notificationCenter: NotificationCenter
    private let lock = NSLock()
    private var storedEnabled: Bool
    private var storedBlurEnabled: Bool
    private var recordingDepth = 0

    public init(
        host: LinuxGlassHost,
        enabled: Bool = true,
        blurEnabled: Bool = true,
        notificationCenter: NotificationCenter = .default
    ) {
        self.host = host
        self.storedEnabled = enabled
        self.storedBlurEnabled = blurEnabled
        self.notificationCenter = notificationCenter
    }

    public var available: Bool {
        host.isAvailable
    }

    public var enabled: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedEnabled
        }
        set {
            let changed: Bool
            lock.lock()
            changed = storedEnabled != newValue
            storedEnabled = newValue
            lock.unlock()
            if changed {
                notificationCenter.post(name: systemLiquidGlassDidChange, object: nil)
            }
        }
    }

    public var blurEnabled: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedBlurEnabled
        }
        set {
            let changed: Bool
            lock.lock()
            changed = storedBlurEnabled != newValue
            storedBlurEnabled = newValue
            lock.unlock()
            if changed {
                notificationCenter.post(name: systemLiquidGlassDidChange, object: nil)
            }
        }
    }

    public var isRecording: Bool {
        lock.lock()
        defer { lock.unlock() }
        return recordingDepth > 0
    }

    public func makeSurface(_ style: PlatformGlassStyle) -> PlatformGlassSurface? {
        let blur: Bool
        lock.lock()
        let isEnabled = storedEnabled
        blur = storedBlurEnabled
        lock.unlock()
        guard host.isAvailable && isEnabled else { return nil }
        let descriptor = LinuxGlassDescriptor(style, blurEnabled: blur)
        return host.makeSurface(descriptor).map {
            LinuxGlassSurface($0, initialCornerRadius: CGFloat(descriptor.cornerRadius))
        }
    }

    public func makeGroup(flipped: Bool, spacing: CGFloat) -> PlatformGlassGroup? {
        lock.lock()
        let isEnabled = storedEnabled
        lock.unlock()
        guard host.isAvailable && isEnabled else { return nil }
        let safeSpacing = Double(spacing)
        let clampedSpacing = safeSpacing.isFinite ? max(0, safeSpacing) : 0
        return host.makeGroup(flipped: flipped, spacing: clampedSpacing).map(LinuxGlassGroup.init)
    }

    public func beginRecording() {
        let started: Bool
        lock.lock()
        started = recordingDepth == 0
        recordingDepth += 1
        lock.unlock()
        if started {
            host.setRecording(true)
        }
    }

    public func endRecording() {
        let stopped: Bool
        lock.lock()
        guard recordingDepth > 0 else {
            lock.unlock()
            return
        }
        recordingDepth -= 1
        stopped = recordingDepth == 0
        lock.unlock()
        if stopped {
            host.setRecording(false)
        }
    }
}
