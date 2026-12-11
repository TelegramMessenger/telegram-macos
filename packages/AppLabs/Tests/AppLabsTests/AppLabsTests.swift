#if DEBUG
import Darwin
import XCTest
@testable import AppLabs

@objc(LoomLabScene_test_requiresAccount)
final class AccountLabFixture: NSObject {
    @objc var context: AnyObject?
}

final class AppLabsTests: XCTestCase {
    func testOfflineAccountSceneSelection() {
        XCTAssertFalse(LoomParityLab.wantsOfflineAccount(environment: [:]))
        for scene in ["media-account", "settings-resize", "plugin-history-reads", "test.requiresAccount"] {
            XCTAssertTrue(LoomParityLab.wantsOfflineAccount(environment: ["TG_LOOM_LAB_SCENE": scene]), scene)
            XCTAssertFalse(LoomParityLab.wantsOfflineAccount(environment: [
                "TG_LOOM_LAB_SCENE": scene,
                "TG_LOOM_LAB_OFFLINE_ACCOUNT": "0"
            ]), scene)
        }
        XCTAssertFalse(LoomParityLab.wantsOfflineAccount(environment: ["TG_LOOM_LAB_SCENE": "strengthmeter"]))
    }

    func testOfflineGuardAddressClassification() {
        for address in ["::", "::1", "::ffff:127.0.0.1", "::ffff:127.255.255.255"] {
            XCTAssertTrue(AppLabDiagnostics.isLocalIPv6(ipv6(address)), address)
        }
        for address in ["::2", "2001:db8::1", "::ffff:126.255.255.255", "::ffff:128.0.0.1"] {
            XCTAssertFalse(AppLabDiagnostics.isLocalIPv6(ipv6(address)), address)
        }
    }

    private func ipv6(_ text: String) -> in6_addr {
        var address = in6_addr()
        XCTAssertEqual(inet_pton(AF_INET6, text, &address), 1)
        return address
    }
}
#endif
