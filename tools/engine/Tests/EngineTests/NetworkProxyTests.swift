import EncryptionProvider
import Foundation
import NetworkPrimitives
import SwiftSignalKit
@testable import TelegramCore
import XCTest

final class NetworkProxyTests: XCTestCase {
    private final class QuietEngine: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
        let kind = NetworkEngineKind.rust, datacenterId = 2
        private(set) var context: MTContext!
        private(set) weak var delegate: NetworkEngineSessionDelegate?
        var requestService: NetworkEngineRequestService { self }

        func makeEngine(context: MTContext) -> NetworkEngine {
            self.context = context
            return self
        }

        func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession {
            self.delegate = delegate
            return self
        }

        func setPaused(_ paused: Bool) {}
        func setOnline(_ online: Bool) {}
        func awaitLaunchLead() {}
        func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
        func stop() {}
        func add(_ request: NetworkEngineRequest) -> Disposable { EmptyDisposable }
    }

    private final class Listener: MTContextChangeListener {
        var heard: [MTSystemProxy?] = []

        func contextApiEnvironmentUpdated(_ context: MTContext, apiEnvironment: MTApiEnvironment) { heard.append(apiEnvironment.systemProxy) }
    }

    private let office = MTSystemProxy.socks5(host: "proxy.example.com", port: 1080)

    private func makeContext() -> MTContext {
        MTContext(serialization: Serialization(), encryptionProvider: PortableEncryptionProvider(), apiEnvironment: MTApiEnvironment(deviceModelName: nil), isTestingEnvironment: true, useTempAuthKeys: true)
    }

    func testAChosenProxyThatIsInUseAlreadyKeepsTheStatus() throws {
        let engine = QuietEngine()
        let arguments = NetworkInitializationArguments(
            apiId: 1, apiHash: "", languagesCategory: "", appVersion: "", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]),
            externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil), encryptionProvider: PortableEncryptionProvider(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false,
            networkEngineFactory: engine)
        let network = try XCTUnwrap(awaited(initializedNetwork(
            accountId: AccountRecordId(rawValue: 1), arguments: arguments, supplementary: true, datacenterId: 2, keychain: Keychain(get: { _ in nil }, set: { _, _ in }, remove: { _ in }), basePath: testLogs.path,
            testingEnvironment: true, languageCode: nil, proxySettings: nil, networkSettings: nil, phoneNumber: nil, useRequestTimeoutTimers: false, appConfiguration: .defaultValue, awaitsLaunchLead: false
        )))
        var status: ConnectionStatus?
        let following = network.connectionStatus.start(next: { status = $0 })
        defer { following.dispose() }

        engine.context.updateApiEnvironment { [office] in $0?.withUpdatedSystemProxy(office) }
        engine.delegate?.networkSessionConnectionStateChanged(NetworkEngineConnectionState(
            isNetworkAvailable: true, isConnected: true, isUpdatingConnectionContext: false, isPerformingServiceTasks: false, proxyAddress: "proxy.example.com", proxyHasConnectionIssues: false))
        network.updateProxySettings(ProxyServerSettings(host: "proxy.example.com", port: 1080, connection: .socks5(username: "", password: "")))
        XCTAssertEqual(engine.context.apiEnvironment.chosenProxySettings?.ip, "proxy.example.com")
        XCTAssertEqual(status, .online(proxyAddress: "proxy.example.com"))
        network.updateProxySettings(nil)
        XCTAssertNil(engine.context.apiEnvironment.chosenProxySettings)
        XCTAssertEqual(status, .waitingForNetwork)
    }

    func testBackupAddressesAreNotLookedUpAroundTheProxyOfTheSystem() {
        let context = makeContext()
        var lookups = 0
        context.discover = {
            lookups += 1
            return EmptyDisposable
        }
        for proxy in [.waiting, office] {
            context.updateApiEnvironment { $0?.withUpdatedSystemProxy(proxy) }
            context.beginExplicitBackupAddressDiscovery()
            XCTAssertEqual(context.apiEnvironment.systemProxy, proxy)
            XCTAssertEqual(lookups, 0)
        }
        context.updateApiEnvironment { $0?.withUpdatedSystemProxy(.direct) }
        XCTAssertEqual(context.apiEnvironment.systemProxy, .direct)
        XCTAssertEqual(lookups, 1, "the lookup that waited")

        for isConnected in [false, true] {
            let other = makeContext()
            other.discover = context.discover
            other.updateApiEnvironment { [office] in $0?.withUpdatedSystemProxy(office) }
            if isConnected {
                other.beginExplicitBackupAddressDiscovery()
                other.reportTransportSchemeSuccess(forDatacenterId: 2, transportScheme: MTTransportScheme(MTDatacenterAddress(ip: "127.0.0.1", port: 443, preferForMedia: false, restrictToTcp: false, cdn: false, preferForProxy: false, secret: nil)))
            }
            other.updateApiEnvironment { $0?.withUpdatedSystemProxy(.direct) }
            XCTAssertEqual(other.apiEnvironment.systemProxy, .direct)
            XCTAssertEqual(lookups, 1, "nobody needs one")
        }
    }

    func testAListenerThatJoinsLateHearsTheProxyInUse() {
        let context = makeContext(), listener = Listener()
        context.updateApiEnvironment { [office] in $0?.withUpdatedSystemProxy(office) }
        context.add(listener)
        XCTAssertEqual(listener.heard, [office])
        context.updateApiEnvironment { $0?.withUpdatedSystemProxy(.direct) }
        XCTAssertEqual(context.apiEnvironment.systemProxy, .direct)
        XCTAssertEqual(listener.heard, [office, .direct])
    }
}
