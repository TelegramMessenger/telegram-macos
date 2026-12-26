import Foundation
import PlatformServices

final class RecordingNotifications: PlatformNotifications {
    var status = PlatformNotificationAuthorization.authorized, grants = true, sounds = true
    private(set) var posted: [PlatformNotificationRequest] = [], removed: Set<String> = [], categories: [PlatformNotificationCategory] = [], questions = 0
    weak var delegate: PlatformNotificationsDelegate?
    let isSupported = true

    func setCategories(_ categories: [PlatformNotificationCategory]) { self.categories = categories }
    func requestAuthorization(_ completion: @escaping (Bool) -> Void) {
        questions += 1
        status = grants ? .authorized : .denied
        completion(grants)
    }
    func authorizationStatus(_ completion: @escaping (PlatformNotificationAuthorization) -> Void) { completion(status) }
    func soundsEnabled(_ completion: @escaping (Bool) -> Void) { completion(sounds) }
    func post(_ request: PlatformNotificationRequest, completion: ((Error?) -> Void)?) { posted.append(request) }
    func delivered(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) {
        DispatchQueue.main.async { [self] in completion(posted.map { PlatformDeliveredNotification(identifier: $0.identifier, userInfo: $0.userInfo) }.filter { !removed.contains($0.identifier) }) }
    }
    func pending(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) { completion([]) }
    func removeDelivered(identifiers: [String]) { DispatchQueue.main.async { [self] in removed.formUnion(identifiers) } }
    func removePending(identifiers: [String]) {}
}
