import Foundation
import PlatformServices

final class RecordingNotifications: PlatformNotifications {
    var status = PlatformNotificationAuthorization.authorized, grants = true, sounds = true, answer: (@escaping () -> Void) -> Void = { $0() }
    private(set) var categories: [PlatformNotificationCategory] = [], questions = 0
    var whenAskedForPending: () -> Void = {}
    var posted: [PlatformNotificationRequest] = [], removed: Set<String> = [], removedPending: Set<String> = []
    weak var delegate: PlatformNotificationsDelegate?
    let isSupported = true

    func setCategories(_ categories: [PlatformNotificationCategory]) { self.categories = categories }
    func requestAuthorization(_ completion: @escaping (Bool) -> Void) {
        questions += 1
        status = grants ? .authorized : .denied
        completion(grants)
    }
    func authorizationStatus(_ completion: @escaping (PlatformNotificationAuthorization) -> Void) { answer { [self] in completion(status) } }
    func soundsEnabled(_ completion: @escaping (Bool) -> Void) { answer { [self] in completion(sounds) } }
    func post(_ request: PlatformNotificationRequest, completion: ((Error?) -> Void)?) { posted.append(request) }
    private var sent: [PlatformDeliveredNotification] { posted.map { PlatformDeliveredNotification(identifier: $0.identifier, userInfo: $0.userInfo) } }
    func delivered(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) { DispatchQueue.main.async { [self] in completion(sent.filter { !removed.contains($0.identifier) }) } }
    func pending(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) { DispatchQueue.main.async { [self] in whenAskedForPending(); completion(sent) } }
    func removeDelivered(identifiers: [String]) { DispatchQueue.main.async { [self] in removed.formUnion(identifiers) } }
    func removePending(identifiers: [String]) { removedPending.formUnion(identifiers) }
}
