import TelegramCore
import XCTest
@testable import TelegramUtils

final class NetworkConnectingStatusTests: XCTestCase {
    func testTextAndProgressForEachConnectionStatus() {
        let cases: [(ConnectionStatus, String, Bool)] = [
            (.connecting(proxyAddress: nil, proxyHasConnectionIssues: false), TelegramUtils.L.connectionStatus.connecting, true),
            (.connecting(proxyAddress: "proxy", proxyHasConnectionIssues: false), TelegramUtils.L.connectionStatus.connectingToProxy, true),
            (.connecting(proxyAddress: "", proxyHasConnectionIssues: false), TelegramUtils.L.connectionStatus.connectingToProxy, true),
            (.connecting(proxyAddress: "proxy", proxyHasConnectionIssues: true), TelegramUtils.L.connectionStatus.connectingToProxy, true),
            (.waitingForNetwork, TelegramUtils.L.connectionStatus.waitingForNetwork, true),
            (.updating(proxyAddress: nil), TelegramUtils.L.connectionStatus.updating, true),
            (.online(proxyAddress: nil), "", false),
        ]
        XCTAssertEqual(Set(cases.map { $0.1 }).count, 5)

        for (state, expectedText, expectedProgress) in cases {
            let status = NetworkConnectingStatus.core(state)
            XCTAssertEqual(status.text, expectedText, "\(state)")
            XCTAssertEqual(status.shouldAddProgress, expectedProgress, "\(state)")
        }
    }
}
