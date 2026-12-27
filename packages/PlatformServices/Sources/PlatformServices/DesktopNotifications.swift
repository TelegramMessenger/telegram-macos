import Dispatch
import Foundation

open class DesktopNotifications: PlatformNotifications {
    public struct Key: Hashable {
        public let account: Int64?
        public let identifier: String

        public init(_ request: PlatformNotificationRequest) {
            account = request.userInfo["accountId"] as? Int64
            identifier = request.identifier
        }
    }

    package static func replyResponse(_ text: String?) -> PlatformNotificationResponse? {
        text.flatMap { $0.utf8.count <= 16_384 && $0.contains(where: { !$0.isWhitespace }) ? .replied($0) : nil }
    }
    package static func writePicture(_ image: PlatformImage, to file: URL, createDirectory: Bool = false) -> Bool {
        guard let png = PlatformPNG.notification(image) else { return false }
        if createDirectory, (try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)) == nil { return false }
        return (try? PlatformFiles.store(png, to: file)) != nil
    }

    private final class Work: @unchecked Sendable {
        let body: () -> Void
        init(_ body: @escaping () -> Void) { self.body = body }
    }

    public weak var delegate: PlatformNotificationsDelegate?
    private let isolate: (@escaping () -> Void) -> Void
    private let deliver: (@escaping () -> Void) -> Void
    private let sounds: () -> PlatformSounds
    private let soundPause: TimeInterval
    private let quitTimeout: TimeInterval
    private let lock = NSLock()
    private var supported = true
    private var observation: PlatformObservation?
    private var replies: [String: PlatformNotificationReplyAction] = [:]
    private var lastSound = -TimeInterval.infinity
    private var quitting: PlatformObservation?
    private var hasQuit = false

    public init(label: String, isolate: ((@escaping () -> Void) -> Void)? = nil,
                deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) },
                sounds: @escaping () -> PlatformSounds = { Platform.current.sounds }, soundPause: TimeInterval = 0.5, quitTimeout: TimeInterval = 1) {
        let queue = DispatchQueue(label: label)
        self.isolate = isolate ?? { body in
            let work = Work(body)
            queue.async { work.body() }
        }
        (self.deliver, self.sounds, self.soundPause, self.quitTimeout) = (deliver, sounds, soundPause, quitTimeout)
    }

    deinit { observation?.cancel() }

    public var isSupported: Bool { lock.withLock { supported } }

    public func setCategories(_ categories: [PlatformNotificationCategory]) {
        run { center in
            center.limitToThisRun()
            center.replies = [:]
            for category in categories { center.replies[category.identifier] = category.reply }
        }
    }

    public func requestAuthorization(_ completion: @escaping (Bool) -> Void) { authorizationStatus { completion($0 == .authorized) } }
    open func authorizationStatus(_ completion: @escaping (PlatformNotificationAuthorization) -> Void) { dispatch { completion(.unsupported) } }
    open func soundsEnabled(_ completion: @escaping (Bool) -> Void) { requestAuthorization(completion) }
    open func post(_ request: PlatformNotificationRequest, completion: ((Error?) -> Void)?) {}
    public func delivered(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) { read({ $0.deliveredItems() }, completion) }
    public func pending(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) { read({ $0.pendingItems() }, completion) }
    open func removeDelivered(identifiers: [String]) {}
    open func removePending(identifiers: [String]) {}
    open func removeEarlierRuns() {}
    open func removeShown() {}
    open func deliveredItems() -> [PlatformDeliveredNotification] { [] }
    open func pendingItems() -> [PlatformDeliveredNotification] { [] }

    public final func keep(_ observation: PlatformObservation) { self.observation = observation }
    public final func setSupported(_ value: Bool) { lock.withLock { supported = value } }
    public final func replyAction(for categoryIdentifier: String?) -> PlatformNotificationReplyAction? { categoryIdentifier.flatMap { replies[$0] } }
    public final func dispatch(_ body: @escaping () -> Void) { deliver(body) }
    public final func deliverDelivered(_ notification: PlatformDeliveredNotification, completion: ((Error?) -> Void)? = nil) {
        deliver { [weak self] in
            self?.delegate?.platformNotificationDelivered(notification)
            completion?(nil)
        }
    }
    public final func deliverResponse(_ notification: PlatformDeliveredNotification, _ response: PlatformNotificationResponse) { deliver { [weak self] in self?.delegate?.platformNotification(notification, didReceive: response) } }

    public final func playSound(of request: PlatformNotificationRequest, defaultSound: String? = nil) {
        let file = request.soundFile, now = ProcessInfo.processInfo.systemUptime
        guard file != nil || (request.soundName != nil && defaultSound != nil), now - lastSound >= soundPause else { return }
        lastSound = now
        dispatch { [sounds] in
            if let file { sounds().playInterfaceEffect(contentsOf: URL(fileURLWithPath: file)) }
            else { defaultSound.flatMap(sounds().sound(named:))?.play() }
        }
    }

    public final func limitToThisRun() {
        guard quitting == nil else { return }
        removeEarlierRuns()
        quitting = NotificationCenter.default.observe([Platform.current.application.notification(.willTerminate)]) { [weak self] in self?.quit() }
    }

    private func quit() {
        let removed = DispatchSemaphore(value: 0)
        isolate { [self] in
            hasQuit = true
            removeShown()
            removed.signal()
        }
        _ = removed.wait(timeout: .now() + quitTimeout)
    }

    public final func run(ifReleased fallback: (() -> Void)? = nil, _ body: @escaping (DesktopNotifications) -> Void) {
        isolate { [weak self, deliver] in
            if let self, !self.hasQuit { body(self) }
            else if let fallback { deliver(fallback) }
        }
    }

    private func read(_ items: @escaping (DesktopNotifications) -> [PlatformDeliveredNotification], _ completion: @escaping ([PlatformDeliveredNotification]) -> Void) {
        run(ifReleased: { completion([]) }) { center in
            let values = items(center)
            center.dispatch { completion(values) }
        }
    }
}

package protocol DesktopNotificationQueue: DesktopNotifications {}
package extension DesktopNotificationQueue {
    func onQueue(ifReleased fallback: (() -> Void)? = nil, _ body: @escaping (Self) -> Void) { run(ifReleased: fallback) { ($0 as? Self).map(body) } }
}
extension DesktopNotifications: DesktopNotificationQueue {}
