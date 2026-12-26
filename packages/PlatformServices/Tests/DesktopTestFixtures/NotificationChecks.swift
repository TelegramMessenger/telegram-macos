import Foundation
import PlatformServices
import XCTest

package func label(_ notification: PlatformDeliveredNotification) -> String {
    "\(notification.identifier)/\(notification.userInfo["accountId"] as? Int64 ?? 0)"
}

package func labels(_ read: (@escaping ([PlatformDeliveredNotification]) -> Void) -> Void) -> [String] {
    var names: [String] = []
    read { names = $0.map(label) }
    return names
}

package final class NotificationDelegate: PlatformNotificationsDelegate {
    package var log: [String] = []
    package private(set) var lastResponseRevision: String?

    package init() {}

    package func platformNotificationDelivered(_ notification: PlatformDeliveredNotification) { log.append("delivered " + label(notification)) }

    package func platformNotification(_ notification: PlatformDeliveredNotification, didReceive response: PlatformNotificationResponse) {
        lastResponseRevision = notification.userInfo["revision"] as? String
        switch response {
        case .opened: log.append("opened " + label(notification))
        case let .replied(text): log.append("replied \(text) " + label(notification))
        case .dismissedWithButton: log.append("dismissed " + label(notification))
        }
    }
}

extension XCTestCase {
    package func checkConcurrentPosts(_ center: DesktopNotifications) {
        let completed = expectation(description: "completed")
        completed.expectedFulfillmentCount = 200
        completed.assertForOverFulfill = true
        DispatchQueue.concurrentPerform(iterations: 200) { index in
            center.post(PlatformNotificationRequest(identifier: "m\(index % 20)", title: "", body: "", userInfo: ["accountId": Int64(1)])) { error in
                XCTAssertNil(error)
                completed.fulfill()
            }
        }
        wait(for: [completed], timeout: 10)
        let listed = expectation(description: "listed")
        center.delivered { delivered in
            XCTAssertEqual(Set(delivered.map(\.identifier)).count, 20)
            XCTAssertEqual(delivered.count, 20)
            listed.fulfill()
        }
        wait(for: [listed], timeout: 10)
    }
}
