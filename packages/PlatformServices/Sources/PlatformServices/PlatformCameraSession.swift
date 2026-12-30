import Foundation

public enum PlatformCameraFailure: String, Error, Equatable {
    case permissionDenied
    case deviceRemoved
    case unavailable, noCamera, noMicrophone
}

public enum PlatformCameraEvent: Equatable {
    case frame(PlatformVideoFrame, timestampNanoseconds: Int64)
    case failed(PlatformCameraFailure)
}

public protocol PlatformCameraSession: AnyObject {
    func start(preview: PlatformVideoSurface?, receive: @escaping (PlatformCameraEvent) -> Void)
    func stop()
}

public extension PlatformCameraSession {
    func start(_ receive: @escaping (PlatformCameraEvent) -> Void) { start(preview: nil, receive: receive) }
}

public final class PlatformCameraStream: PlatformCameraSession {
    private final class Capture {
        weak var preview: PlatformVideoSurface?
        let receive: (PlatformCameraEvent) -> Void
        var waitingForAccess = true
        var observation: PlatformObservation?
        var lastTimestamp: Int64 = -1
        var presented = false
        var pending: PlatformCameraEvent?
        var ended = false

        init(preview: PlatformVideoSurface?, receive: @escaping (PlatformCameraEvent) -> Void) {
            self.preview = preview
            self.receive = receive
        }
    }

    private let lock = NSLock()
    private let permissions: PlatformCapturePermissions
    private let open: (@escaping (PlatformCameraEvent) -> Void) -> PlatformObservation?
    private var current: Capture?
    private var clearing: PlatformVideoSurface?
    private var delivering = false

    public init(permissions: PlatformCapturePermissions, open: @escaping (@escaping (PlatformCameraEvent) -> Void) -> PlatformObservation?) {
        self.permissions = permissions
        self.open = open
    }

    deinit { stop() }

    public func start(preview: PlatformVideoSurface?, receive: @escaping (PlatformCameraEvent) -> Void) {
        let capture = Capture(preview: preview, receive: receive)
        guard lock.withLock({
            guard current == nil else { return false }
            current = capture
            return true
        }) else { return }

        let status = permissions.status(of: .video)
        switch status {
        case .denied, .granted:
            begin(capture, granted: status == .granted)
        case .undetermined:
            permissions.request(.video) { [weak self, weak capture] granted in
                guard let self, let capture else { return }
                self.begin(capture, granted: granted)
            }
        }
    }

    public func stop() {
        let capture: Capture? = lock.withLock {
            guard let capture = current else { return nil }
            current = nil
            if capture.presented { clearing = capture.preview }
            return capture
        }
        capture?.observation?.cancel()
        deliver()
    }

    private func begin(_ capture: Capture, granted: Bool) {
        guard lock.withLock({
            guard current === capture, capture.waitingForAccess else { return false }
            capture.waitingForAccess = false
            return true
        }) else { return }
        guard granted else { return accept(.failed(.permissionDenied), for: capture) }
        let observation = open { [weak self, weak capture] event in
            guard let self, let capture else { return }
            self.accept(event, for: capture)
        }
        guard let observation else { return accept(.failed(.unavailable), for: capture) }
        let stopped = lock.withLock {
            guard current === capture else { return true }
            capture.observation = observation
            return false
        }
        if stopped { observation.cancel() }
    }

    private func accept(_ event: PlatformCameraEvent, for capture: Capture) {
        let accepted = lock.withLock {
            guard current === capture, !capture.ended else { return false }
            if case let .frame(_, timestamp) = event {
                guard timestamp > capture.lastTimestamp else { return false }
                capture.lastTimestamp = timestamp
            } else {
                capture.ended = true
            }
            capture.pending = event
            return true
        }
        if accepted { deliver() }
    }

    private func deliver() {
        guard lock.withLock({
            guard !delivering else { return false }
            delivering = true
            return true
        }) else { return }
        while let action = lock.withLock(nextAction) { action() }
    }

    private func nextAction() -> (() -> Void)? {
        if let preview = clearing {
            clearing = nil
            return preview.clear
        }
        guard let capture = current, let event = capture.pending else {
            delivering = false
            return nil
        }
        capture.pending = nil
        switch event {
        case let .frame(frame, _):
            let preview = capture.preview
            capture.presented = preview != nil
            return {
                preview?.show(frame)
                if self.lock.withLock({ self.current === capture }) { capture.receive(event) }
            }
        case .failed:
            current = nil
            return {
                capture.observation?.cancel()
                capture.preview?.clear()
                capture.receive(event)
            }
        }
    }
}
