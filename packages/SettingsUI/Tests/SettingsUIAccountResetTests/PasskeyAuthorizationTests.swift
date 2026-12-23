import Foundation
import PlatformServices
import XCTest
@testable import SettingsUI

final class PasskeyAuthorizationTests: XCTestCase {
    func testARegisteredPasskeyIsSentWithAURLSafeIdentifier() {
        let registration = PlatformPasskeyRegistration(credentialID: Data([0xFB, 0xEF, 0xFF, 0x01]), clientDataJSON: Data("{}".utf8), attestation: Data([7]))
        guard case let .authorized(id, clientData, attestation) = PasskeyAuthorization.outcome(.success(registration)) else { return XCTFail("not authorized") }
        XCTAssertEqual(id, "--__AQ")
        XCTAssertEqual(clientData, "{}")
        XCTAssertEqual(attestation, Data([7]))
    }

    func testCancelledFailedAndUnreadableRegistrationsAreToldApart() {
        guard case .cancelled = PasskeyAuthorization.outcome(.failure(.cancelled)) else { return XCTFail("cancelled") }
        guard case .failed = PasskeyAuthorization.outcome(.failure(.failed)) else { return XCTFail("failed") }
        let unreadable = PlatformPasskeyRegistration(credentialID: Data(), clientDataJSON: Data([0xFF, 0xFE]), attestation: Data())
        guard case .failed = PasskeyAuthorization.outcome(.success(unreadable)) else { return XCTFail("unreadable client data") }
    }
}
