@testable import ClientApp
import ClientTestSupport
import Foundation
import LoomCore
import LoomTelegramAPI
import NetworkPrimitives
import Postbox
import SwiftSignalKit
@testable import TelegramApi
@testable import TelegramCore
import XCTest

final class ClientRequestsTests: SampleProfileTests {
    private final class Server: NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
        let kind = NetworkEngineKind.rust, datacenterId = 2, sent = Atomic<[(name: String, payload: Data)]>(value: [])
        var requestService: NetworkEngineRequestService { self }

        func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
        func setPaused(_ paused: Bool) {}
        func setOnline(_ online: Bool) {}
        func awaitLaunchLead() {}
        func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
        func stop() {}

        func add(_ request: NetworkEngineRequest) -> Disposable {
            let name = String(request.metadata.description.prefix { $0 != "(" })
            _ = sent.modify { $0 + [(name, request.payload)] }
            let info = NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0)
            if name == "channels.getParticipant" { request.completed(.failure(NetworkEngineRequestFailure(error: MTRpcError(errorCode: 400, errorDescription: "USER_NOT_PARTICIPANT"), info: info))) }
            guard name == "account.getAuthorizations" else { return ActionDisposable {} }
            func device(_ hash: Int64) -> Api.Authorization {
                .authorization(.init(flags: hash == 0 ? 1 : 0, hash: hash, deviceModel: "Device", platform: "", systemVersion: "", apiId: 1, appName: "App", appVersion: "1", dateCreated: 1, dateActive: 1, ip: "", country: "", region: ""))
            }
            let answer = Api.account.Authorizations.authorizations(.init(authorizationTtlDays: 180, authorizations: [0, 21, 22].map(device)))
            DispatchQueue.main.async { request.completed(.success(NetworkEngineResponse(result: BoxedMessage(answer), info: info))) }
            return ActionDisposable {}
        }
    }

    private let server = Server()
    private var answers: [String] = []

    private func account(_ run: SampleProfile, sample: Bool) -> ClientAccount {
        let old = run.account
        let network = Network.makeForTesting(engine: server, basePath: old.basePath + "/requests", encryptionProvider: old.network.encryptionProvider)
        network.shouldKeepConnection.set(.single(true))
        let account = Account(accountManager: run.sample.app.session.manager, id: old.id, basePath: old.basePath, testingEnvironment: true, postbox: old.postbox, network: network, networkArguments: old.networkArguments, peerId: old.peerId,
                              auxiliaryMethods: old.auxiliaryMethods, supplementary: true, isSupportUser: false)
        return ClientAccount(account, accounts: .single([]), labels: run.labels, avatars: run.avatars, sample: sample, proxy: .single(.null), appearance: run.sample.app.appearance)
    }

    private func call() -> LoomCall {
        LoomCall(token: LoomCallToken { [weak self] in self?.answers.append("\($0)") }) { _, _ in }
    }

    private func write(_ account: ClientAccount, _ write: LoomAppDataWrite, _ arguments: [Value]) throws { account.write(try XCTUnwrap(LoomWriteRequest(write, arguments)), call()) }

    private func payloads(_ name: String) -> [Data] { server.sent.with { $0.filter { $0.name == name }.map(\.payload) } }

    func testOnlyTheChosenSessionIsEnded() throws {
        let run = try sample(), account = account(run, sample: false)
        var known = 0
        let watching = account.context.activeSessionsContext.state.start(next: { known = $0.sessions.count })
        defer { watching.dispose() }
        XCTAssertTrue(run.wait { known == 3 })
        XCTAssertNil(LoomWriteRequest(.terminateSession, ["0"]))
        try write(account, .terminateSession, ["23"])
        XCTAssertTrue(run.wait { answers.count == 1 })
        XCTAssertEqual(payloads("account.resetAuthorization"), [])
        try write(account, .terminateSession, ["22"])
        XCTAssertTrue(run.wait { !payloads("account.resetAuthorization").isEmpty })
        try write(account, .removeWebSession, ["402"])
        XCTAssertTrue(run.wait { !payloads("account.resetWebAuthorization").isEmpty })
        XCTAssertEqual(payloads("account.resetAuthorization"), [Api.functions.account.resetAuthorization(hash: 22).1.makeData()])
        XCTAssertEqual(payloads("account.resetWebAuthorization"), [Api.functions.account.resetWebAuthorization(hash: 402).1.makeData()])
        XCTAssertEqual(payloads("auth.resetAuthorizations") + payloads("account.resetWebAuthorizations"), [])
    }

    func testOnlyTheChosenPersonIsUnblocked() throws {
        let run = try sample(), account = account(run, sample: false), person = ClientSample.blocked[0]
        try write(account, .unblock, ["5000000001"])
        try write(account, .unblock, [.peerKey(person)])
        XCTAssertTrue(run.wait { !payloads("contacts.unblock").isEmpty })
        let input = try XCTUnwrap(run.peer(person).flatMap(apiInputPeer))
        XCTAssertEqual(payloads("contacts.unblock"), [Api.functions.contacts.unblock(flags: 0, id: input).1.makeData()])
    }

    func testOnlyTheChosenMemberIsRemoved() throws {
        let run = try sample(), account = account(run, sample: false), club = ClientSampleChannels.club, chosen = ClientSampleChannels.flyers[8]
        let removing = account.peers.change(.remove, chosen.id, in: club, rights: []).start()
        defer { removing.dispose() }
        XCTAssertTrue(run.wait { !payloads("channels.editBanned").isEmpty })
        let place = try XCTUnwrap(apiInputChannel(club)), person = try XCTUnwrap(removedMemberInputPeer(chosen)), rights = TelegramChatBannedRights(flags: [.banReadMessages], untilDate: Int32.max)
        XCTAssertEqual(payloads("channels.editBanned"), [Api.functions.channels.editBanned(channel: place, participant: person, bannedRights: rights.apiBannedRights).1.makeData()])
    }

    func testOnlyTheOpenedPrivacyRuleIsSent() throws {
        let run = try sample(), account = account(run, sample: true)
        let save = try XCTUnwrap(LoomActionRequest(.savePrivacyRule, [["setting": "nobody"]]))
        XCTAssertTrue(run.wait {
            account.openPrivacy("bio")
            account.perform(save, call())
            return !payloads("account.setPrivacy").isEmpty
        })
        XCTAssertEqual(Set(payloads("account.setPrivacy")), [Api.functions.account.setPrivacy(key: .inputPrivacyKeyAbout, rules: [.inputPrivacyValueDisallowAll]).1.makeData()])
    }

    func testARuleSavedAfterTheArchiveSettingsKeepsThem() throws {
        let run = try sample(), account = account(run, sample: true)
        account.perform(try XCTUnwrap(LoomActionRequest(.setArchiveField, ["keepArchivedFolders", true])), call())
        XCTAssertTrue(run.wait { payloads("account.setGlobalPrivacySettings").count == 1 })
        account.openPrivacy("presence")
        account.perform(try XCTUnwrap(LoomActionRequest(.savePrivacyRule, [["setting": "contacts", "hideReadTime": true]])), call())
        XCTAssertTrue(run.wait { payloads("account.setGlobalPrivacySettings").count == 2 })
        let stored = awaited(account.engine.data.get(TelegramEngine.EngineData.Item.Configuration.GlobalPrivacy()))
        XCTAssertEqual([stored?.keepArchivedFolders, stored?.hideReadTime], [true, true])
    }

    func testProfileChangesCarryWhatWasTyped() throws {
        let run = try sample(), account = account(run, sample: false), id = Value.peerKey(run.account.peerId)
        account.perform(try XCTUnwrap(LoomActionRequest(.setUsername, ["alex_new"])), call())
        try write(account, .updateProfile, ["Alex", "New", .null])
        try write(account, .setUsernameActive, [id, "alexsample", false])
        XCTAssertTrue(run.wait { ["account.updateUsername", "account.updateProfile", "account.toggleUsername"].allSatisfy { !payloads($0).isEmpty } })
        XCTAssertEqual(payloads("account.updateUsername"), [Api.functions.account.updateUsername(username: "alex_new").1.makeData()])
        XCTAssertEqual(payloads("account.updateProfile"), [Api.functions.account.updateProfile(flags: 3, firstName: "Alex", lastName: "New", about: nil).1.makeData()])
        XCTAssertEqual(payloads("account.toggleUsername"), [Api.functions.account.toggleUsername(username: "alexsample", active: .boolFalse).1.makeData()])
    }
}
