import Foundation
import PlatformServices
import XCTest
@testable import PlatformLinux
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

final class LinuxCodeSigningTests: XCTestCase {
    private final class FakeCodeSigningHost: LinuxCodeSigningHost {
        var running: PlatformCodeIdentity?
        var identities: [String: PlatformCodeIdentity] = [:]
        var queriedPaths: [String] = []
        var customPeer: PlatformSocketPeer?

        func runningIdentity() -> PlatformCodeIdentity? { running }

        func identity(atPath path: String) -> PlatformCodeIdentity? {
            queriedPaths.append(path)
            return identities[path]
        }

        func peer(ofSocket descriptor: Int32) -> PlatformSocketPeer? {
            customPeer ?? LinuxCodeSigning.socketPeer(descriptor)
        }
    }

    private let helper = IsolatedHelper(name: "LoomCMSVerifier", operations: [])
    private let sampleCertificate = Data([0x30, 0x82, 0x01, 0x0a, 0x01, 0x02, 0x03])

    func testWithoutVerifierNothingIsTrusted() {
        let signing = LinuxCodeSigning()
        let signature = Data([0x01, 0x02, 0x03])
        let message = Data("message".utf8)
        for algorithm in [PlatformSignatureAlgorithm.rsaSHA256, .ecdsaSHA256] {
            XCTAssertFalse(signing.verify(signature, of: message, algorithm: algorithm, certificate: sampleCertificate))
            XCTAssertFalse(signing.verify(signature, of: Data(), algorithm: algorithm, certificate: sampleCertificate))
        }
    }

    func testVerifierClosureReceivesBoundedInputsAndDecidesTrust() {
        var calls: [(signature: Data, message: Data, algorithm: PlatformSignatureAlgorithm, certificate: Data)] = []
        var verdict = true
        let signing = LinuxCodeSigning(verifySignature: { signature, message, algorithm, certificate in
            calls.append((signature, message, algorithm, certificate))
            return verdict
        })
        let message = Data("message".utf8)
        let signature = Data([0xaa, 0xbb, 0xcc])

        XCTAssertFalse(signing.verify(Data(), of: message, algorithm: .ecdsaSHA256, certificate: sampleCertificate))
        XCTAssertFalse(signing.verify(signature, of: message, algorithm: .ecdsaSHA256, certificate: Data()))
        XCTAssertFalse(signing.verify(Data(repeating: 1, count: 8193), of: message, algorithm: .rsaSHA256, certificate: sampleCertificate))
        XCTAssertFalse(signing.verify(signature, of: message, algorithm: .rsaSHA256, certificate: Data(repeating: 0x30, count: 65537)))
        XCTAssertTrue(calls.isEmpty)

        XCTAssertTrue(signing.verify(signature, of: message, algorithm: .ecdsaSHA256, certificate: sampleCertificate))
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls[0].signature, signature)
        XCTAssertEqual(calls[0].message, message)
        XCTAssertEqual(calls[0].algorithm, .ecdsaSHA256)
        XCTAssertEqual(calls[0].certificate, sampleCertificate)

        let maxSignature = Data(repeating: 2, count: 8192)
        let maxCertificate = Data(repeating: 0x30, count: 65536)
        XCTAssertTrue(signing.verify(maxSignature, of: Data(), algorithm: .rsaSHA256, certificate: maxCertificate))
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls[1].signature, maxSignature)
        XCTAssertEqual(calls[1].message, Data())
        XCTAssertEqual(calls[1].algorithm, .rsaSHA256)
        XCTAssertEqual(calls[1].certificate, maxCertificate)

        verdict = false
        XCTAssertFalse(signing.verify(signature, of: message, algorithm: .ecdsaSHA256, certificate: sampleCertificate))
        XCTAssertEqual(calls.count, 3)
    }

    func testIdentityValidationAndServiceBindingRequireExactMatch() throws {
        let host = FakeCodeSigningHost()
        let bundleURL = URL(fileURLWithPath: "/opt/telegram/LoomCMSVerifier")
        var factoryCalls: [(URL, PlatformCodeIdentity)] = []
        let signing = LinuxCodeSigning(host: host) { helper, url, identity in
            factoryCalls.append((url, identity))
            return HeadlessIsolatedHelpers.service(helper) { _, _ in .success(Data()) }
        }

        host.running = PlatformCodeIdentity(identifier: "", team: "Team", certificate: sampleCertificate)
        XCTAssertNil(signing.runningIdentity)
        host.running = PlatformCodeIdentity(identifier: "Telegram", team: "", certificate: sampleCertificate)
        XCTAssertNil(signing.runningIdentity)
        host.running = PlatformCodeIdentity(identifier: "Telegram", team: "Team", certificate: Data())
        XCTAssertNil(signing.runningIdentity)
        host.running = PlatformCodeIdentity(identifier: "App\0Bad", team: "Team", certificate: sampleCertificate)
        XCTAssertNil(signing.runningIdentity)
        host.running = PlatformCodeIdentity(identifier: "Telegram", team: "Team", certificate: sampleCertificate, certificateName: "Name\0Bad")
        XCTAssertNil(signing.runningIdentity)

        let actual = PlatformCodeIdentity(identifier: "ru.keepcoder.Telegram.LoomCMSVerifier", team: "TelegramTeam", certificate: sampleCertificate, certificateName: "Telegram Linux")
        host.running = actual
        XCTAssertEqual(signing.runningIdentity, actual)

        host.identities[bundleURL.displayPath] = actual
        XCTAssertEqual(signing.identity(ofBundleAt: bundleURL), actual)
        XCTAssertEqual(host.queriedPaths, [bundleURL.displayPath])

        let remoteURL = try XCTUnwrap(URL(string: "https://example.com/LoomCMSVerifier"))
        XCTAssertNil(signing.identity(ofBundleAt: remoteURL))
        XCTAssertEqual(host.queriedPaths.count, 1)

        let expectedWithoutName = PlatformCodeIdentity(identifier: actual.identifier, team: actual.team, certificate: actual.certificate)
        XCTAssertNotNil(signing.service(helper, inBundleAt: bundleURL, signedAs: expectedWithoutName))
        XCTAssertEqual(factoryCalls.count, 1)
        XCTAssertEqual(factoryCalls[0].1, actual)

        let badIdentities = [
            PlatformCodeIdentity(identifier: "other", team: actual.team, certificate: actual.certificate),
            PlatformCodeIdentity(identifier: actual.identifier, team: "other", certificate: actual.certificate),
            PlatformCodeIdentity(identifier: actual.identifier, team: actual.team, certificate: Data([0x30, 0x00])),
            PlatformCodeIdentity(identifier: actual.identifier, team: "", certificate: actual.certificate),
            PlatformCodeIdentity(identifier: "bad\0id", team: actual.team, certificate: actual.certificate),
        ]
        for bad in badIdentities {
            XCTAssertNil(signing.service(helper, inBundleAt: bundleURL, signedAs: bad))
        }
        XCTAssertNil(signing.service(helper, inBundleAt: URL(fileURLWithPath: "/opt/telegram/missing"), signedAs: expectedWithoutName))
        XCTAssertEqual(factoryCalls.count, 1)

        let unsignedDefault = LinuxCodeSigning()
        XCTAssertNil(unsignedDefault.runningIdentity)
        XCTAssertNil(unsignedDefault.identity(ofBundleAt: bundleURL))
        XCTAssertNil(unsignedDefault.service(helper, inBundleAt: bundleURL, signedAs: expectedWithoutName))
        XCTAssertEqual(unsignedDefault.check(bundleAt: bundleURL, requirement: "anchor apple"), .unsigned)
        XCTAssertNil(unsignedDefault.requirement("anchor apple"))
    }

    #if os(Linux)
    #if canImport(Glibc)
    private let stream = Int32(SOCK_STREAM.rawValue)
    #else
    private let stream = SOCK_STREAM
    #endif

    func testPeerOfUnixSocketUsesSO_PEERCREDAndRejectsOtherDescriptors() throws {
        let signing = LinuxCodeSigning()
        var pair: [Int32] = [-1, -1]
        XCTAssertEqual(socketpair(AF_UNIX, stream, 0, &pair), 0)
        let peer = try XCTUnwrap(signing.peer(ofSocket: pair[0]))
        XCTAssertEqual(peer.processIdentifier, getpid())
        XCTAssertEqual(peer.processVersion, UInt32(truncatingIfNeeded: try XCTUnwrap(LinuxProcessStatus(getpid())).startTime))
        XCTAssertEqual(signing.peer(ofSocket: pair[1]), peer)
        pair.forEach { close($0) }
        XCTAssertNil(signing.peer(ofSocket: pair[0]))
        XCTAssertNil(signing.peer(ofSocket: -1))
    }
    #endif
}
