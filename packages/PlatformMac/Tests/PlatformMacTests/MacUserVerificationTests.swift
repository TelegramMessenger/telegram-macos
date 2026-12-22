import LocalAuthentication
import PlatformServices
import XCTest
@testable import PlatformMac

@available(macOS 10.15, *)
private final class FakeContext: LAContext {
    var policies: [LAPolicy] = []
    var reasons: [String] = []
    var reply: ((Bool, Error?) -> Void)?
    var invalidations = 0
    var available = false
    private var type = LABiometryType.none
    let evaluatedType: LABiometryType

    init(evaluatedType: LABiometryType = .none) { self.evaluatedType = evaluatedType }

    override var biometryType: LABiometryType { type }

    override func canEvaluatePolicy(_ policy: LAPolicy, error: NSErrorPointer) -> Bool {
        type = evaluatedType
        return policy == .deviceOwnerAuthenticationWithBiometrics && available
    }

    override func evaluatePolicy(_ policy: LAPolicy, localizedReason: String, reply: @escaping (Bool, Error?) -> Void) {
        policies.append(policy)
        reasons.append(localizedReason)
        self.reply = reply
    }

    override func invalidate() { invalidations += 1 }
}

@available(macOS 10.15, *)
final class MacUserVerificationTests: XCTestCase {
    private func drainMain() {
        let drained = expectation(description: "drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }

    func testTheFirstReadAlreadyKnowsTheBiometry() {
        for (type, kind) in [(.touchID, .fingerprint), (.faceID, .face), (.none, nil)] as [(LABiometryType, PlatformBiometryKind?)] {
            for available in [true, false] {
                let context = FakeContext(evaluatedType: type)
                context.available = available
                XCTAssertEqual(MacUserVerification { context }.biometry, PlatformBiometry(kind: kind, isAvailable: available))
            }
        }
    }

    func testEachMethodKeepsItsPolicyAndAnswersOnTheMainThread() {
        for (method, policy) in [(.biometrics, .deviceOwnerAuthenticationWithBiometricsOrWatch), (.deviceOwner, .deviceOwnerAuthentication)] as [(PlatformUserVerificationMethod, LAPolicy)] {
            let context = FakeContext(), answered = expectation(description: "answered")
            let request = MacUserVerification { context }.verify(method, reason: "unlock Telegram") { result in
                XCTAssertTrue(Thread.isMainThread)
                if case let .failure(error) = result { XCTFail("\(error)") }
                answered.fulfill()
            }
            XCTAssertEqual(context.policies, [policy])
            XCTAssertEqual(context.reasons, ["unlock Telegram"])
            DispatchQueue.global().async { context.reply?(true, nil) }
            wait(for: [answered], timeout: 5)
            request.cancel()
        }
    }

    func testEveryRefusalHasItsReason() {
        for (code, expected) in [(.userCancel, .cancelled), (.systemCancel, .cancelled), (.biometryNotEnrolled, .unavailable), (.biometryNotAvailable, .unavailable), (.biometryLockout, .unavailable), (.passcodeNotSet, .unavailable), (.authenticationFailed, .failed), (.userFallback, .failed)] as [(LAError.Code, PlatformUserVerificationError)] {
            let context = FakeContext()
            var found: PlatformUserVerificationError?
            let request = MacUserVerification { context }.verify(.biometrics, reason: "unlock") { if case let .failure(error) = $0 { found = error } }
            context.reply?(false, LAError(code))
            drainMain()
            XCTAssertEqual(found, expected)
            request.cancel()
        }
    }

    func testACancelledRequestClosesThePromptAndStaysSilent() {
        let context = FakeContext()
        var request: PlatformObservation? = MacUserVerification { context }.verify(.biometrics, reason: "unlock") { _ in XCTFail("cancelled") }
        context.reply?(true, nil)
        XCTAssertNotNil(request)
        request = nil
        XCTAssertEqual(context.invalidations, 1)
        drainMain()
    }
}
