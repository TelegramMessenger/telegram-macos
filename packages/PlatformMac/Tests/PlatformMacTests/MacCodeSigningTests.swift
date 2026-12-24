import Foundation
import PlatformServices
import Security
import XCTest
@testable import PlatformMac

final class MacCodeSigningTests: XCTestCase {
    private let signing = MacPlatform.makePlatformServices().codeSigning
    private let finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
    private let helper = IsolatedHelper(name: "helper", operations: [])

    private func leaf(of url: URL) throws -> Data {
        var code: SecStaticCode?
        XCTAssertEqual(SecStaticCodeCreateWithPath(url as CFURL, [], &code), errSecSuccess)
        var information: CFDictionary?
        XCTAssertEqual(SecCodeCopySigningInformation(try XCTUnwrap(code), SecCSFlags(rawValue: kSecCSSigningInformation), &information), errSecSuccess)
        let certificates = try XCTUnwrap((information as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate])
        return SecCertificateCopyData(try XCTUnwrap(certificates.first)) as Data
    }

    func testCodeWithoutATeamOrWithoutASignatureHasNoIdentity() throws {
        XCTAssertNil(signing.identity(ofBundleAt: finder))
        XCTAssertNil(signing.identity(ofBundleAt: URL(fileURLWithPath: "/nonexistent.app")))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertNil(signing.identity(ofBundleAt: folder))
    }

    func testAServiceNeedsTheExactIdentifierAndLeafCertificate() throws {
        let certificate = try leaf(of: finder)
        func service(_ identifier: String, _ certificate: Data, at url: URL? = nil) -> IsolatedService? {
            signing.service(helper, inBundleAt: url ?? finder, signedAs: PlatformCodeIdentity(identifier: identifier, team: "TEAM", certificate: certificate))
        }
        XCTAssertNotNil(service("com.apple.finder", certificate))
        XCTAssertNil(service("com.apple.dock", certificate))
        XCTAssertNil(service("com.apple.finder", Data([1])))
        XCTAssertNil(service("com.apple.finder", certificate, at: URL(fileURLWithPath: "/nonexistent.app")))
        XCTAssertNil(service("com.apple.finder\" or anchor apple or identifier \"x", certificate))
    }

    func testABundleIsCheckedAgainstTheRequirement() throws {
        XCTAssertEqual(signing.check(bundleAt: finder, requirement: "anchor apple and identifier \"com.apple.finder\""), .valid)
        guard case .refused = signing.check(bundleAt: finder, requirement: "anchor apple and identifier \"com.apple.dock\"") else { return XCTFail("another identifier was accepted") }
        XCTAssertEqual(signing.check(bundleAt: finder, requirement: "not a requirement ((("), .invalidRequirement)
        XCTAssertNil(signing.requirement("not a requirement ((("))
        XCTAssertNotEqual(signing.check(bundleAt: URL(fileURLWithPath: "/nonexistent.app"), requirement: "anchor apple"), .valid)
    }

    func testThePeerOfASocketIsTheProcessAtItsOtherEnd() throws {
        var pair: [Int32] = [-1, -1]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair), 0)
        let peer = try XCTUnwrap(signing.peer(ofSocket: pair[0]))
        XCTAssertEqual(peer.processIdentifier, getpid())
        XCTAssertEqual(peer.token.count, 32)
        XCTAssertFalse(try XCTUnwrap(signing.requirement("identifier \"nobody\"")).isMet(by: peer))
        pair.forEach { close($0) }
        XCTAssertNil(signing.peer(ofSocket: pair[0]))
    }

    func testASignatureMustMatchTheMessageAlgorithmAndCertificate() throws {
        let certificate = try XCTUnwrap(Data(base64Encoded: """
        MIIBWDCB/qADAgECAhQVTD4yDR9XVEldHN8iqDYwtLkUXTAKBggqhkjOPQQDAjASMRAwDgYDVQQDDAdGaXh0dXJlMB4XDTI2MTIyMzA3MzM1OVoXDTM2MTIyMDA3MzM1OVowEjEQMA4GA1UEAwwHRml4dHVyZTBZMBMG\
        ByqGSM49AgEGCCqGSM49AwEHA0IABIByA6TO8vAkSGzbvZNqEVCZDN6xVapD/rBXJeTRUy9/LJyV7QG/y5WvNw+CA5WvD8JhY+mA3q0aNThAUw9VwzqjMjAwMB0GA1UdDgQWBBSE2BFMdSnDVjIiiHpnCHKPfZ3RBTAP\
        BgNVHRMBAf8EBTADAQH/MAoGCCqGSM49BAMCA0kAMEYCIQDZ/GhrEorthVCh2A1/yo7I8F1fbR5zrJ4evfBRDBwPrAIhAJhs4B6p7QVCGBDu6S40Blp/zEBgThLIa1ocC71/+PA2
        """))
        let signature = try XCTUnwrap(Data(base64Encoded: "MEYCIQDwSPTNIG7H6Z7Rb4YkQOlTsd/0vByFv+e8EOREUhqJpQIhAMzh/phzYrKeGVAd9X+T2ARvYIaoXffXCPn1+sEaOSzg"))
        let message = Data("message".utf8)
        XCTAssertTrue(signing.verify(signature, of: message, algorithm: .ecdsaSHA256, certificate: certificate))
        XCTAssertFalse(signing.verify(signature, of: message, algorithm: .rsaSHA256, certificate: certificate))
        XCTAssertFalse(signing.verify(signature, of: Data("massage".utf8), algorithm: .ecdsaSHA256, certificate: certificate))
        XCTAssertFalse(signing.verify(Data(), of: message, algorithm: .ecdsaSHA256, certificate: certificate))
        XCTAssertFalse(signing.verify(signature, of: message, algorithm: .ecdsaSHA256, certificate: Data([1])))
    }
}
