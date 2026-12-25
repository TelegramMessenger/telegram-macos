import PlatformServices
import XCTest

final class PlatformUserVerificationTests: XCTestCase {
    func testWithoutAProviderNobodyIsVerified() {
        let verification = HeadlessUserVerification(), answered = expectation(description: "answered")
        XCTAssertEqual(verification.biometry, .none)
        XCTAssertFalse(verification.isAvailable)
        XCTAssertTrue(HeadlessUserVerification(biometry: PlatformBiometry(kind: .fingerprint, isAvailable: true)).isAvailable)
        answered.expectedFulfillmentCount = 2
        let requests = [PlatformUserVerificationMethod.biometrics, .deviceOwner].map {
            verification.verify($0, reason: "unlock") { result in
                if case .failure(.unavailable) = result {} else { XCTFail("\(result)") }
                answered.fulfill()
            }
        }
        wait(for: [answered], timeout: 5)
        requests.forEach { $0.cancel() }
    }

    func testACancelledRequestIsNotAnswered() {
        let verification = HeadlessUserVerification(), drained = expectation(description: "drained")
        verification.results[.biometrics] = .success(())
        verification.verify(.biometrics, reason: "unlock") { _ in XCTFail("cancelled") }.cancel()
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }
}
