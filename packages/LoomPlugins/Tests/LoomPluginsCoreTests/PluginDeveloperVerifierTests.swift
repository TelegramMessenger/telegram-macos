import ContentDigest
import Foundation
import LoomAssetHelper
import LoomAssetWire
import PlatformServices
import XCTest
@testable import LoomPluginsCore
import LoomPluginsTestSupport

final class PluginDeveloperVerifierTests: XCTestCase {
    private final class Signing: PlatformCodeSigning {
        var runningIdentity: PlatformCodeIdentity?
        var helper: PlatformCodeIdentity?
        var requests = 0
        var pinned: PlatformCodeIdentity?
        var checked: [(message: Data, algorithm: PlatformSignatureAlgorithm, certificate: Data)] = []
        var accepts = true
        var record: LoomCMSSignerRecord?
        var offersService = true

        init(app: PlatformCodeIdentity?, helper: PlatformCodeIdentity?) { (runningIdentity, self.helper) = (app, helper) }

        func identity(ofBundleAt url: URL) -> PlatformCodeIdentity? { helper }

        func service(_ helper: IsolatedHelper, inBundleAt url: URL, signedAs identity: PlatformCodeIdentity) -> IsolatedService? {
            pinned = identity
            guard offersService else { return nil }
            return HeadlessIsolatedHelpers.service(helper) { [self] _, _ in
                requests += 1
                return record.map { .success($0.encoded) } ?? .failure(.unsupportedInput)
            }
        }

        func verify(_ signature: Data, of message: Data, algorithm: PlatformSignatureAlgorithm, certificate: Data) -> Bool {
            checked.append((message, algorithm, certificate))
            return accepts
        }
    }

    private let certificate = Data([1, 2, 3])
    private let digest = Data(repeating: 9, count: 32)
    private let helper = URL(fileURLWithPath: "/helper.xpc")

    private func identity(_ identifier: String = LoomPluginDeveloperVerifier.serviceBundleID, team: String = "TEAM",
                          certificate: Data? = nil, name: String? = nil) -> PlatformCodeIdentity {
        PlatformCodeIdentity(identifier: identifier, team: team, certificate: certificate ?? self.certificate, certificateName: name)
    }

    private func verify(_ verifier: LoomPluginDeveloperVerifier, _ signature: Data) -> String? {
        let done = expectation(description: "verified")
        var name: String?
        DispatchQueue.global().async { [digest] in
            name = try? verifier.verify(LoomPluginSignature(keyID: "developer", signature: signature), digest)
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return name
    }

    func testOnlyAHelperSignedLikeTheAppIsUsed() throws {
        let app = identity("app", name: "Developer")
        XCTAssertNotNil(LoomPluginDeveloperVerifier(signing: Signing(app: app, helper: identity()), helper: helper))
        for (app, helper) in [(nil, identity()), (app, nil), (identity("app", team: ""), identity(team: "")), (app, identity("other")),
                              (app, identity(team: "OTHER")), (app, identity(certificate: Data([4])))] {
            let signing = Signing(app: app, helper: helper)
            XCTAssertNil(LoomPluginDeveloperVerifier(signing: signing, helper: self.helper))
            XCTAssertNil(signing.pinned)
        }
        let refusing = Signing(app: app, helper: identity())
        refusing.offersService = false
        XCTAssertNil(LoomPluginDeveloperVerifier(signing: refusing, helper: helper))
        XCTAssertEqual(refusing.pinned, identity())
        XCTAssertThrowsError(try LoomPluginDeveloperVerifier.verify(LoomPluginSignature(keyID: "developer", signature: Data([1])), digest))
    }

    func testAVerifiedSignatureNamesTheDeveloperAndIsRemembered() throws {
        let signing = Signing(app: identity("app", name: "Developer"), helper: identity())
        let record = try XCTUnwrap(LoomCMSSignerRecord(algorithm: .ecdsaSHA256, signature: Data([7]), signedAttributes: nil))
        signing.record = record
        let verifier = try XCTUnwrap(LoomPluginDeveloperVerifier(signing: signing, helper: helper))
        let signature = LoomPluginSignature(keyID: "developer", signature: Data([5]))
        XCTAssertThrowsError(try verifier.verify(signature, digest))
        XCTAssertEqual(signing.requests, 0)
        let fingerprint = LoomPluginPackage.hash(["certificate": certificate]).prefix(16)
        XCTAssertEqual(verify(verifier, Data([5])), "developer:Developer · TEAM · \(fingerprint)")
        XCTAssertEqual(signing.requests, 1)
        XCTAssertEqual(signing.checked.map(\.message), [digest])
        XCTAssertEqual(signing.checked.first?.algorithm, .ecdsaSHA256)
        XCTAssertEqual(signing.checked.first?.certificate, certificate)
        XCTAssertNoThrow(try verifier.verify(signature, digest))
        XCTAssertThrowsError(try verifier.verify(signature, Data(repeating: 8, count: 32)))
        XCTAssertEqual(signing.requests, 1)
    }

    func testARefusedSignatureIsNotRemembered() throws {
        let signing = Signing(app: identity("app"), helper: identity())
        let verifier = try XCTUnwrap(LoomPluginDeveloperVerifier(signing: signing, helper: helper))
        XCTAssertNil(verify(verifier, Data([5])))
        signing.record = LoomCMSSignerRecord(algorithm: .rsaSHA256, signature: Data([7]), signedAttributes: nil)
        signing.accepts = false
        XCTAssertNil(verify(verifier, Data([5])))
        XCTAssertEqual(signing.checked.count, 1)
        signing.accepts = true
        XCTAssertNotNil(verify(verifier, Data([5])))
        XCTAssertEqual(signing.requests, 3)
    }

    func testSignedAttributesMustNameTheDigestAndTheContentType() throws {
        let signing = Signing(app: nil, helper: nil)
        let set = Data([0x31, 0x49]), type = Data([0x30, 0x18, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x09, 0x03,
                         0x31, 0x0b, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x01])
        let prefix = Data([0x30, 0x2f, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x09, 0x04, 0x31, 0x22, 0x04, 0x20])
        let named = prefix + Data(SHA256Digest.hash(digest)), whole = set + type + named
        func accepts(_ attributes: Data, _ digest: Data) throws -> Bool {
            let record = try XCTUnwrap(LoomCMSSignerRecord(algorithm: .rsaSHA256, signature: Data([1]), signedAttributes: attributes))
            return LoomPluginDeveloperVerifier.accepts(record, digest: digest, certificate: certificate, signing: signing)
        }
        XCTAssertFalse(try accepts(set + type, digest))
        XCTAssertFalse(try accepts(set + named, digest))
        XCTAssertFalse(try accepts(whole, Data(repeating: 1, count: 32)))
        XCTAssertFalse(try accepts(whole, Data(repeating: 9, count: 31)))
        XCTAssertTrue(signing.checked.isEmpty)
        XCTAssertTrue(try accepts(whole, digest))
        XCTAssertEqual(signing.checked.map(\.message), [whole])
    }
}
