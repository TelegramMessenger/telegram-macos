import Foundation
import PlatformServices
import XCTest
@testable import PlatformWindows

final class WindowsCodeSigningTests: XCTestCase {
    private final class FakeCodeSigningHost: WindowsCodeSigningHost {
        var running: PlatformCodeIdentity?
        var identities: [String: PlatformCodeIdentity] = [:]
        var rsaResult = false
        var ecdsaResult = false
        var rsaCalls: [(signature: Data, message: Data, certificate: Data)] = []
        var ecdsaCalls: [(signature: Data, message: Data, certificate: Data)] = []
        var queriedPaths: [String] = []

        func runningIdentity() -> PlatformCodeIdentity? { running }

        func identity(atPath path: String) -> PlatformCodeIdentity? {
            queriedPaths.append(path)
            return identities[path]
        }

        func verifyRSASHA256(signature: Data, message: Data, certificate: Data) -> Bool {
            rsaCalls.append((signature, message, certificate))
            return rsaResult
        }

        func verifyECDSASHA256(signature: Data, message: Data, certificate: Data) -> Bool {
            ecdsaCalls.append((signature, message, certificate))
            return ecdsaResult
        }
    }

    private let helper = IsolatedHelper(name: "helper", operations: [])
    private let sampleCertificate = Data([0x30, 0x82, 0x01, 0x0a, 0x01, 0x02, 0x03])
    private let sampleECDSASignature = Data([0x30, 0x06, 0x02, 0x01, 0x01, 0x02, 0x01, 0x02])

    private static let ecdsaP256CertificateBase64 =
        "MIIBWDCB/qADAgECAhQVTD4yDR9XVEldHN8iqDYwtLkUXTAKBggqhkjOPQQDAjASMRAwDgYDVQQDDAdGaXh0dXJlMB4XDTI2MTIyMzA3MzM1OVoXDTM2MTIyMDA3MzM1OVowEjEQMA4GA1UEAwwHRml4dHVyZTBZMBMG" +
        "ByqGSM49AgEGCCqGSM49AwEHA0IABIByA6TO8vAkSGzbvZNqEVCZDN6xVapD/rBXJeTRUy9/LJyV7QG/y5WvNw+CA5WvD8JhY+mA3q0aNThAUw9VwzqjMjAwMB0GA1UdDgQWBBSE2BFMdSnDVjIiiHpnCHKPfZ3RBTAP" +
        "BgNVHRMBAf8EBTADAQH/MAoGCCqGSM49BAMCA0kAMEYCIQDZ/GhrEorthVCh2A1/yo7I8F1fbR5zrJ4evfBRDBwPrAIhAJhs4B6p7QVCGBDu6S40Blp/zEBgThLIa1ocC71/+PA2"
    private static let ecdsaP256SignatureBase64 =
        "MEYCIQDwSPTNIG7H6Z7Rb4YkQOlTsd/0vByFv+e8EOREUhqJpQIhAMzh/phzYrKeGVAd9X+T2ARvYIaoXffXCPn1+sEaOSzg"

    private static let ecdsaP384CertificateBase64 =
        "MIIBijCCARCgAwIBAgIJAIDWnpKgWA4DMAoGCCqGSM49BAMCMCwxFDASBgNVBAoTC0ZpeHR1cmVUZWFtMRQwEgYDVQQDEwtGaXh0dXJlUDM4NDAeFw0yNjEyMjMxOTM4MjdaFw0zNjEyMjQxOTM4MjdaMCwxFDASBgNVBAoTC0ZpeHR1cmVUZWFtMRQwEgYDVQQDEwtGaXh0dXJlUDM4NDB2MBAGByqGSM49AgEGBSuBBAAiA2IABC8iKMFKftwbukx0UrLJyaCPO55JY4SyYdVaClRcTsAtdKRQ11HubR8GOmshGHGlt1e1k8CojOr/jK/xMXFhdLCgUdwvdTlDeviwXiSwIy9DhtGv2T/vIIwD617WXd8TDDAKBggqhkjOPQQDAgNoADBlAjBxTNvh+sosLfDoA1Eu9sZC/HKaQQOOS5rignMQcZe27qA+x4l3/V3kuZeKC1exPJwCMQCqjzdEv62xSAOhjebjOV07AZT6ZpUdFL8SU9pqwDi3ZhBuE0GjI7UzNhSX9ymIYJA="
    private static let ecdsaP384SignatureBase64 =
        "MGQCMBp7X/prGBPSCrYSOijW4KL9GpCcnCdMfELhdm879ygJmT4WETJtwsHzUUEYbKUEwQIwKgedxGoRM48vgmthR5RauxA/+fFElcqKZjQee9cgO3d8KRn0r8vwau8NI7nUZdft"

    private static let rsa2048CertificateBase64 =
        "MIIC1jCCAb6gAwIBAgIIFJ2F+9XvUFgwDQYJKoZIhvcNAQELBQAwKzEUMBIGA1UEChMLRml4dHVyZVRlYW0xEzARBgNVBAMTCkZpeHR1cmVSU0EwHhcNMjYxMjIzMTkzNzQwWhcNMzYxMjI0MTkzNzQwWjArMRQwEgYDVQQKEwtGaXh0dXJlVGVhbTETMBEGA1UEAxMKRml4dHVyZVJTQTCCASIwDQYJKoZIhvcNAQEBBQADggEPADCCAQoCggEBANkpPrvYjM+Zu6SG7ZDUP/INjD5SAGwj5krlG9IH3Lnpirn2NmEe1GYBG97LLg85VefbmG/xLTaQjt7K6eboau4mL1F3YAQD1cLVFTuL4AmuVfXx7Z0EhSiXh2y9teKupp89n5kc2H4TbUAtdCaXi66UIX9WM002odV5jJaEkzL28ZGIuNrzSQuvKaTzSjnjkG8irLAIM2y3BDcLO0SP78HVTu8/wBO4sQhTfukgI0t0BDv9qeAfnFPNebRucZ9JmtZL6Opxr4xGFjI0P7HhyJOhsYf/MyuT3IXS+4aNE5QVgwl8sVShJEhMOKyG/4g1+rhs+u1hydFbZudDRNqzgwUCAwEAATANBgkqhkiG9w0BAQsFAAOCAQEAgZ+AnyqlSu6Wz19FMV6qslr8W/18z5Edi58dR4lDhSITmqkO2Upf6VS+SOTVWE7glx6VkWcyq0XhDHRTbo9mj1f/KocPRzlOALQHGFj2+F6WAEJknFWT+L9+OaRKxCCxySe05OY2A//Tn+BBzVrC9AqZ6DSYrxOzED9oVZTBXTz/ij3TDD6rapc6srUk93Au9d8aVJI5XhWhqeupZpbcOSUxDH13XduDprWSjKbVGuDsw9UHL7cTXiAwBnmOsjN6Tm94/iJO92PAM0iRjIhIy+mw+iFB7qZxOk4wcZMHX3IxWsvMZAbUpHFnM885ZiUGbIVEaCZmNWXG2Ye9Fgn5+A=="
    private static let rsa2048SignatureBase64 =
        "K3ypw7yiAbq553Efw+5vdIBteL4qPCFfa9kW5NM2LgkPkzkI2WN+FAqq2Sp17pyAGZsDmFnzY4x22baSzd0D6eyuCvU/eeyyq9x7u6lDF2ATY3IBP9PKKEgCvTm+OSfJDapT7R6huvUiBPB6kaKaJeAQlSN6T1C62Yxml7ScboIDpGUNWRna02WVKh0DhaUR7I0USpqOvMPNXGA9GNqc8OpCZQ2dAcOGE+NLwOegwPrLEYtf9+VIzISfQc6EkbyrFLCTxYizjlka8C25cCqcvuhiDgefVnwMH4XF12SuMluSG/ZsQYHFVRYZEpQlloP3qI88Dw9BvyIovW6iwvqQGQ=="
    private static let rsa2048EmptyMessageSignatureBase64 =
        "iWJ/Ird13zy6ls3iQFCdDFc/CINe5nhDn53Ttzf/3IjaWPyw9sbeXXnYkHj0YV9CfupCz4yYRamoH8j4xeiiYF4e4Wd5FFABBLAxBg/hU0wSvJuS7T5PABz/55T5qLZWzZBXijYWbCxGJMkjyIVMf72GZk26hMQyr3/5nuTKGSIuaYS3gDNEGblqay0vOHCmXul0YJVdqJ0/2VoGg+Gjaby+mERzVztwgYOvoDc2ZNl0iM76V7DThb6n6sE/H6Y74lLtJpf9vYZFiSPOiA9wVyYNaYo5h0uebOpv1cvvydX9pLfZmxQV3ZVOCltQ1GCFkAPCxgzj/7kJdUGekOMV6w=="

    func testECDSADERConversionHandlesLeadingZeroSignByteShortIntegersAndLongLengths() throws {
        let p256Sig = try XCTUnwrap(Data(base64Encoded: Self.ecdsaP256SignatureBase64))
        let p256Raw = try XCTUnwrap(WindowsCodeSigning.ecdsaP1363(fromDER: p256Sig, componentLength: 32))
        XCTAssertEqual(p256Raw.count, 64)
        XCTAssertEqual(p256Raw.first, 0xf0)
        XCTAssertEqual(p256Raw[32], 0xcc)

        let shortDER = Data([0x30, 0x07, 0x02, 0x02, 0x00, 0x80, 0x02, 0x01, 0x05])
        let padded = try XCTUnwrap(WindowsCodeSigning.ecdsaP1363(fromDER: shortDER, componentLength: 4))
        XCTAssertEqual([UInt8](padded), [0, 0, 0, 0x80, 0, 0, 0, 0x05])

        var r521 = [UInt8](repeating: 0x11, count: 66)
        r521[0] = 0x01
        var s521 = [UInt8](repeating: 0x22, count: 66)
        s521[0] = 0x80
        let body: [UInt8] = [0x02, 66] + r521 + [0x02, 67, 0x00] + s521
        let der521 = Data([0x30, 0x81, UInt8(body.count)] + body)
        let raw521 = try XCTUnwrap(WindowsCodeSigning.ecdsaP1363(fromDER: der521, componentLength: 66))
        XCTAssertEqual([UInt8](raw521), r521 + s521)
        XCTAssertNil(WindowsCodeSigning.ecdsaP1363(fromDER: der521, componentLength: 48))
        XCTAssertNil(WindowsCodeSigning.ecdsaP1363(fromDER: shortDER, componentLength: 0))
        XCTAssertNil(WindowsCodeSigning.ecdsaP1363(fromDER: shortDER, componentLength: 67))
    }

    func testECDSADERParserRejectsMalformedAndMalleableSignatures() {
        let invalid: [Data] = [
            Data(),
            Data([0x30, 0x06, 0x02, 0x01, 0x01, 0x02, 0x01]),
            Data([0x31, 0x06, 0x02, 0x01, 0x01, 0x02, 0x01, 0x02]),
            Data([0x30, 0x06, 0x02, 0x01, 0x01, 0x02, 0x01, 0x02, 0x00]),
            Data([0x30, 0x09, 0x02, 0x01, 0x01, 0x02, 0x01, 0x02, 0x02, 0x01, 0x03]),
            Data([0x30, 0x06, 0x02, 0x01, 0x80, 0x02, 0x01, 0x02]),
            Data([0x30, 0x06, 0x02, 0x01, 0x01, 0x02, 0x01, 0xff]),
            Data([0x30, 0x07, 0x02, 0x02, 0x00, 0x01, 0x02, 0x01, 0x02]),
            Data([0x30, 0x06, 0x02, 0x01, 0x00, 0x02, 0x01, 0x02]),
            Data([0x30, 0x06, 0x02, 0x01, 0x01, 0x02, 0x01, 0x00]),
            Data([0x30, 0x80, 0x02, 0x01, 0x01, 0x02, 0x01, 0x02]),
            Data([0x30, 0x81, 0x06, 0x02, 0x01, 0x01, 0x02, 0x01, 0x02]),
            Data([0x30, 0x06, 0x03, 0x01, 0x01, 0x02, 0x01, 0x02]),
            Data([0x30, 0x05, 0x02, 0x00, 0x02, 0x01, 0x02]),
        ]
        for candidate in invalid {
            XCTAssertNil(WindowsCodeSigning.parseECDSADERSignature(candidate))
            XCTAssertNil(WindowsCodeSigning.ecdsaP1363(fromDER: candidate, componentLength: 32))
        }
    }

    func testVerifyValidatesInputsAndRoutesByAlgorithm() {
        let host = FakeCodeSigningHost()
        host.rsaResult = true
        host.ecdsaResult = true
        let signing = WindowsCodeSigning(host: host)

        XCTAssertFalse(signing.verify(Data(), of: Data("msg".utf8), algorithm: .rsaSHA256, certificate: sampleCertificate))
        XCTAssertFalse(signing.verify(Data([1, 2]), of: Data("msg".utf8), algorithm: .rsaSHA256, certificate: Data()))
        XCTAssertFalse(signing.verify(Data(repeating: 1, count: 8193), of: Data(), algorithm: .rsaSHA256, certificate: sampleCertificate))
        XCTAssertFalse(signing.verify(Data([1, 2]), of: Data(), algorithm: .rsaSHA256, certificate: Data(repeating: 1, count: 65537)))
        XCTAssertFalse(signing.verify(Data([1, 2, 3, 4]), of: Data("msg".utf8), algorithm: .ecdsaSHA256, certificate: sampleCertificate))
        XCTAssertTrue(host.rsaCalls.isEmpty)
        XCTAssertTrue(host.ecdsaCalls.isEmpty)

        XCTAssertTrue(signing.verify(Data([9, 8, 7]), of: Data("rsa".utf8), algorithm: .rsaSHA256, certificate: sampleCertificate))
        XCTAssertEqual(host.rsaCalls.count, 1)
        XCTAssertEqual(host.rsaCalls[0].message, Data("rsa".utf8))
        XCTAssertTrue(host.ecdsaCalls.isEmpty)

        XCTAssertTrue(signing.verify(sampleECDSASignature, of: Data(), algorithm: .ecdsaSHA256, certificate: sampleCertificate))
        XCTAssertEqual(host.ecdsaCalls.count, 1)
        XCTAssertEqual(host.ecdsaCalls[0].signature.count, 132)
        XCTAssertEqual(host.ecdsaCalls[0].signature[65], 0x01)
        XCTAssertEqual(host.ecdsaCalls[0].signature[131], 0x02)
        XCTAssertEqual(host.ecdsaCalls[0].message, Data())

        let oversizedR = Data([0x30, 72, 0x02, 67] + [UInt8](repeating: 0x01, count: 67) + [0x02, 0x01, 0x02])
        XCTAssertFalse(signing.verify(oversizedR, of: Data(), algorithm: .ecdsaSHA256, certificate: sampleCertificate))
        XCTAssertEqual(host.ecdsaCalls.count, 1)
    }

    func testIdentityValidationRejectsMalformedIdentitiesAndNonFileURLs() throws {
        let host = FakeCodeSigningHost()
        let signing = WindowsCodeSigning(host: host)
        let bundleURL = URL(fileURLWithPath: "/app/LoomCMSVerifier.exe")

        host.running = PlatformCodeIdentity(identifier: "", team: "Team", certificate: sampleCertificate)
        XCTAssertNil(signing.runningIdentity)
        host.running = PlatformCodeIdentity(identifier: "App", team: "", certificate: sampleCertificate)
        XCTAssertNil(signing.runningIdentity)
        host.running = PlatformCodeIdentity(identifier: "App", team: "Team", certificate: Data())
        XCTAssertNil(signing.runningIdentity)
        host.running = PlatformCodeIdentity(identifier: "App\0Bad", team: "Team", certificate: sampleCertificate)
        XCTAssertNil(signing.runningIdentity)
        host.running = PlatformCodeIdentity(identifier: "App", team: "Team", certificate: sampleCertificate, certificateName: "Name\0Bad")
        XCTAssertNil(signing.runningIdentity)

        let valid = PlatformCodeIdentity(identifier: "Telegram.exe", team: "Telegram", certificate: sampleCertificate, certificateName: "Telegram FZ-LLC")
        host.running = valid
        XCTAssertEqual(signing.runningIdentity, valid)

        host.identities[bundleURL.displayPath] = valid
        XCTAssertEqual(signing.identity(ofBundleAt: bundleURL), valid)
        XCTAssertEqual(host.queriedPaths, [bundleURL.displayPath])

        let remoteURL = try XCTUnwrap(URL(string: "https://example.com/helper.exe"))
        XCTAssertNil(signing.identity(ofBundleAt: remoteURL))
        XCTAssertEqual(host.queriedPaths.count, 1)
    }

    func testServiceRequiresExactIdentifierTeamAndLeafCertificate() {
        let host = FakeCodeSigningHost()
        let bundleURL = URL(fileURLWithPath: "/app/LoomCMSVerifier.exe")
        let actual = PlatformCodeIdentity(
            identifier: "LoomCMSVerifier.exe",
            team: "Telegram FZ-LLC",
            certificate: sampleCertificate,
            certificateName: "Telegram Publisher"
        )
        host.identities[bundleURL.displayPath] = actual

        var factoryCalls: [(URL, PlatformCodeIdentity)] = []
        let signing = WindowsCodeSigning(host: host) { helper, url, identity in
            factoryCalls.append((url, identity))
            return HeadlessIsolatedHelpers.service(helper) { _, _ in .success(Data()) }
        }

        let expectedWithoutName = PlatformCodeIdentity(
            identifier: actual.identifier,
            team: actual.team,
            certificate: actual.certificate
        )
        XCTAssertNotNil(signing.service(helper, inBundleAt: bundleURL, signedAs: expectedWithoutName))
        XCTAssertEqual(factoryCalls.count, 1)
        XCTAssertEqual(factoryCalls[0].1, actual)

        let wrongIdentifier = PlatformCodeIdentity(identifier: "Other.exe", team: actual.team, certificate: actual.certificate)
        let wrongTeam = PlatformCodeIdentity(identifier: actual.identifier, team: "Other Team", certificate: actual.certificate)
        let wrongCert = PlatformCodeIdentity(identifier: actual.identifier, team: actual.team, certificate: Data([0x30, 0x00]))
        let emptyTeam = PlatformCodeIdentity(identifier: actual.identifier, team: "", certificate: actual.certificate)
        let nulIdentifier = PlatformCodeIdentity(identifier: "Loom\0CMS", team: actual.team, certificate: actual.certificate)
        for bad in [wrongIdentifier, wrongTeam, wrongCert, emptyTeam, nulIdentifier] {
            XCTAssertNil(signing.service(helper, inBundleAt: bundleURL, signedAs: bad))
        }
        XCTAssertNil(signing.service(helper, inBundleAt: URL(fileURLWithPath: "/app/Missing.exe"), signedAs: expectedWithoutName))
        XCTAssertEqual(factoryCalls.count, 1)

        let withoutFactory = WindowsCodeSigning(host: host)
        XCTAssertNil(withoutFactory.service(helper, inBundleAt: bundleURL, signedAs: expectedWithoutName))
    }

    #if os(Windows)
    func testLiveWindowsCNGVerifiesECDSAP256P384AndRSA2048AndRejectsTampering() throws {
        let signing = WindowsCodeSigning()
        let message = Data("message".utf8)
        let tamperedMessage = Data("massage".utf8)

        let p256Cert = try XCTUnwrap(Data(base64Encoded: Self.ecdsaP256CertificateBase64))
        let p256Sig = try XCTUnwrap(Data(base64Encoded: Self.ecdsaP256SignatureBase64))
        XCTAssertTrue(signing.verify(p256Sig, of: message, algorithm: .ecdsaSHA256, certificate: p256Cert))
        XCTAssertFalse(signing.verify(p256Sig, of: message, algorithm: .rsaSHA256, certificate: p256Cert))
        XCTAssertFalse(signing.verify(p256Sig, of: tamperedMessage, algorithm: .ecdsaSHA256, certificate: p256Cert))
        XCTAssertFalse(signing.verify(Data(), of: message, algorithm: .ecdsaSHA256, certificate: p256Cert))
        XCTAssertFalse(signing.verify(p256Sig, of: message, algorithm: .ecdsaSHA256, certificate: Data([1])))
        XCTAssertFalse(signing.verify(p256Sig + Data([0]), of: message, algorithm: .ecdsaSHA256, certificate: p256Cert))
        XCTAssertFalse(signing.verify(p256Sig, of: message, algorithm: .ecdsaSHA256, certificate: p256Cert + Data([0])))
        var flippedP256 = p256Sig
        flippedP256[flippedP256.count - 1] ^= 0x01
        XCTAssertFalse(signing.verify(flippedP256, of: message, algorithm: .ecdsaSHA256, certificate: p256Cert))

        let p384Cert = try XCTUnwrap(Data(base64Encoded: Self.ecdsaP384CertificateBase64))
        let p384Sig = try XCTUnwrap(Data(base64Encoded: Self.ecdsaP384SignatureBase64))
        XCTAssertTrue(signing.verify(p384Sig, of: message, algorithm: .ecdsaSHA256, certificate: p384Cert))
        XCTAssertFalse(signing.verify(p384Sig, of: tamperedMessage, algorithm: .ecdsaSHA256, certificate: p384Cert))
        XCTAssertFalse(signing.verify(p384Sig, of: message, algorithm: .ecdsaSHA256, certificate: p256Cert))
        XCTAssertFalse(signing.verify(p384Sig, of: message, algorithm: .rsaSHA256, certificate: p384Cert))

        let p256Components = try XCTUnwrap(WindowsCodeSigning.parseECDSADERSignature(p256Sig))
        func derSignature(r: [UInt8], s: [UInt8]) -> Data {
            func encodeInt(_ v: [UInt8]) -> [UInt8] {
                let bytes = (v[0] & 0x80) != 0 ? [0x00] + v : v
                return [0x02, UInt8(bytes.count)] + bytes
            }
            let body = encodeInt(r) + encodeInt(s)
            let header: [UInt8] = body.count < 0x80 ? [0x30, UInt8(body.count)] : [0x30, 0x81, UInt8(body.count)]
            return Data(header + body)
        }
        let rTooLongForP256 = derSignature(r: [0x01] + p256Components.r, s: p256Components.s)
        let sTooLongForP256 = derSignature(r: p256Components.r, s: [0x01] + p256Components.s)
        XCTAssertFalse(signing.verify(rTooLongForP256, of: message, algorithm: .ecdsaSHA256, certificate: p256Cert))
        XCTAssertFalse(signing.verify(sTooLongForP256, of: message, algorithm: .ecdsaSHA256, certificate: p256Cert))

        let p384Components = try XCTUnwrap(WindowsCodeSigning.parseECDSADERSignature(p384Sig))
        let rTooLongForP384 = derSignature(r: [0x01] + p384Components.r, s: p384Components.s)
        let sTooLongForP384 = derSignature(r: p384Components.r, s: [0x01] + p384Components.s)
        XCTAssertFalse(signing.verify(rTooLongForP384, of: message, algorithm: .ecdsaSHA256, certificate: p384Cert))
        XCTAssertFalse(signing.verify(sTooLongForP384, of: message, algorithm: .ecdsaSHA256, certificate: p384Cert))

        let rsaCert = try XCTUnwrap(Data(base64Encoded: Self.rsa2048CertificateBase64))
        let rsaSig = try XCTUnwrap(Data(base64Encoded: Self.rsa2048SignatureBase64))
        let rsaEmptySig = try XCTUnwrap(Data(base64Encoded: Self.rsa2048EmptyMessageSignatureBase64))
        XCTAssertTrue(signing.verify(rsaSig, of: message, algorithm: .rsaSHA256, certificate: rsaCert))
        XCTAssertTrue(signing.verify(rsaEmptySig, of: Data(), algorithm: .rsaSHA256, certificate: rsaCert))
        XCTAssertFalse(signing.verify(rsaSig, of: tamperedMessage, algorithm: .rsaSHA256, certificate: rsaCert))
        XCTAssertFalse(signing.verify(rsaSig, of: message, algorithm: .ecdsaSHA256, certificate: rsaCert))
        XCTAssertFalse(signing.verify(rsaSig, of: message, algorithm: .rsaSHA256, certificate: p256Cert))
        XCTAssertFalse(signing.verify(rsaSig, of: message, algorithm: .rsaSHA256, certificate: rsaCert + Data([0])))
        var flippedRSA = rsaSig
        flippedRSA[0] ^= 0x80
        XCTAssertFalse(signing.verify(flippedRSA, of: message, algorithm: .rsaSHA256, certificate: rsaCert))
    }

    func testLiveWindowsAuthenticodeValidatesSignedBinaryAndRejectsTamperedOrUnsignedFiles() throws {
        let signing = WindowsCodeSigning { helper, _, _ in
            HeadlessIsolatedHelpers.service(helper) { _, _ in .success(Data()) }
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("win-codesign-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        XCTAssertNil(signing.runningIdentity)
        XCTAssertNil(signing.identity(ofBundleAt: directory))
        XCTAssertNil(signing.identity(ofBundleAt: directory.appendingPathComponent("missing.exe")))

        let unsignedFile = directory.appendingPathComponent("unsigned.exe")
        try Data("MZ unsigned test payload".utf8).write(to: unsignedFile)
        XCTAssertNil(signing.identity(ofBundleAt: unsignedFile))

        let systemRoot = ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows"
        let candidates = [
            "\(systemRoot)\\System32\\vcruntime140.dll",
            "\(systemRoot)\\System32\\msvcp140.dll",
            "\(systemRoot)\\System32\\mrt.exe",
            "\(systemRoot)\\System32\\appverif.exe",
        ]
        guard let signedPath = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
            throw XCTSkip("No embedded-Authenticode system binary found")
        }
        let signedURL = URL(fileURLWithPath: signedPath)
        let identity = try XCTUnwrap(signing.identity(ofBundleAt: signedURL))
        XCTAssertEqual(identity.identifier.lowercased(), signedURL.lastPathComponent.lowercased())
        XCTAssertFalse(identity.team.isEmpty)
        XCTAssertEqual(identity.certificate.first, 0x30)
        XCTAssertNotNil(identity.certificateName)

        XCTAssertNotNil(signing.service(helper, inBundleAt: signedURL, signedAs: PlatformCodeIdentity(
            identifier: identity.identifier,
            team: identity.team,
            certificate: identity.certificate
        )))
        XCTAssertNil(signing.service(helper, inBundleAt: signedURL, signedAs: PlatformCodeIdentity(
            identifier: "wrong.exe",
            team: identity.team,
            certificate: identity.certificate
        )))
        XCTAssertNil(signing.service(helper, inBundleAt: signedURL, signedAs: PlatformCodeIdentity(
            identifier: identity.identifier,
            team: "Wrong Team",
            certificate: identity.certificate
        )))
        XCTAssertNil(signing.service(helper, inBundleAt: signedURL, signedAs: PlatformCodeIdentity(
            identifier: identity.identifier,
            team: identity.team,
            certificate: Data([0x30, 0x00])
        )))

        var copiedBytes = try Data(contentsOf: signedURL)
        let copiedURL = directory.appendingPathComponent("copied.dll")
        try copiedBytes.write(to: copiedURL)
        XCTAssertEqual(signing.identity(ofBundleAt: copiedURL), identity)

        let tamperIndex = min(256, max(0, copiedBytes.count - 1))
        copiedBytes[tamperIndex] ^= 0xff
        let tamperedURL = directory.appendingPathComponent("tampered.dll")
        try copiedBytes.write(to: tamperedURL)
        XCTAssertNil(signing.identity(ofBundleAt: tamperedURL))
    }
    #endif
}
