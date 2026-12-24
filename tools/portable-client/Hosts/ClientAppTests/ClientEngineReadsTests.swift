@testable import ClientApp
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
@testable import TelegramEngineBackend
import XCTest

final class ClientEngineReadsTests: SampleProfileTests {
    private final class Features: LoomBackendFeatures {
        private(set) var asked: [String] = []

        func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
            guard read.operation == .walletKeys else { return nil }
            emit(LoomAppDataUpdate("keys"))
            return { self.asked.append("closed") }
        }

        func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (Value) -> Void) -> (() -> Void)? { nil }

        func signal(_ read: LoomReadRequest, _ backend: LoomAppDataAccountBackend) -> AppDataSignal? { read.operation == .walletRate ? .single(LoomAppDataUpdate("rate")) : nil }

        func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
            asked.append(action.operation.rawValue)
            return true
        }

        func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
            call.reply("written")
            return true
        }
    }

    private func answer(_ run: SampleProfile, _ operation: LoomAppDataWrite, _ arguments: [Value], from backend: any LoomAppDataBackend) throws -> Result<Value, LoomCallError>? {
        var answer: Result<Value, LoomCallError>?
        backend.write(try XCTUnwrap(LoomWriteRequest(operation, arguments)), LoomCall(token: LoomCallToken { answer = $0 }) { _, _ in })
        XCTAssertTrue(run.wait { answer != nil })
        return answer
    }

    func testARealAccountAsksTheLinkedBackendForItsInviteLinks() throws {
        let run = try sample(), club = Value.peerKey(ClientSampleChannels.club.id)
        let account = ClientAccount(run.account, accounts: .never(), labels: run.labels, avatars: run.avatars, sample: false, proxy: .single(.null), appearance: run.sample.app.appearance)
        var links: Value = .null, details: Value = "waiting"
        let stops = [account.start(try XCTUnwrap(LoomReadRequest(.inviteLinks, [club, .null]))) { links = $0.value },
                     account.start(try XCTUnwrap(LoomReadRequest(.inviteLinkDetails, [club, "https://t.me/+unknown"]))) { details = $0.value }]
        defer { stops.forEach { $0() } }
        XCTAssertTrue(run.wait { links != .null && details != "waiting" })
        XCTAssertEqual(links.fields?["ready"], true)
        XCTAssertEqual(links.fields?["peer"]?.fields?["title"], .string(ClientSampleChannels.club.title))
        XCTAssertEqual(links.fields?["active"], .null)
        XCTAssertEqual(details, .null)
        guard case .failure? = try answer(run, .deleteInviteLink, [club, "https://t.me/+unknown"], from: account) else { return XCTFail("an unknown link was deleted") }
    }

    func testWalletPagesAskTheHostAndStayEmptyWithoutOne() throws {
        let run = try sample(), engine = TelegramEngine(account: run.account), features = Features()
        var hooks = LoomAppDataAccountHooks(visibility: .never()), values: [Value] = []
        let rate = try XCTUnwrap(LoomReadRequest(.walletRate, [])), keys = try XCTUnwrap(LoomReadRequest(.walletKeys, [])), refresh = try XCTUnwrap(LoomActionRequest(.refreshStaking, [])), call = LoomCall { _, _ in }
        func ask(_ hooks: LoomAppDataAccountHooks) throws {
            let backend = LoomAppDataAccountBackend(engine: engine, hooks: hooks), count = values.count
            let stops = [backend.start(rate) { values.append($0.value) }, backend.startScoped(keys, for: call) { values.append($0.value) }]
            stops[1]()
            backend.perform(refresh, call)
            XCTAssertTrue(run.wait { values.count == count + 2 })
        }
        try ask(hooks)
        XCTAssertEqual(values, [.null, .null])
        hooks.features = features
        try ask(hooks)
        XCTAssertEqual(values.suffix(2), ["rate", "keys"])
        XCTAssertEqual(features.asked, ["closed", refresh.operation.rawValue])
        guard case .success("written")? = try answer(run, .cardCollections, [], from: LoomAppDataAccountBackend(engine: engine, hooks: hooks)) else { return XCTFail("the host did not answer") }
    }

    func testChartsAreKeptOnlyWhileTheirPageIsOpen() throws {
        let backend = LoomAppDataAccountBackend(engine: TelegramEngine(account: try sample().account), hooks: LoomAppDataAccountHooks(visibility: .never()))
        let other = LoomAppDataChartStore(parse: { _ in throw CancellationError() })
        var page: LoomAppDataChartStore? = LoomAppDataChartStore(parse: { _ in throw CancellationError() })
        backend.keep(try XCTUnwrap(page))
        XCTAssertTrue(backend.chartStores.first?.value === page)
        page = nil
        backend.keep(other)
        XCTAssertEqual(backend.chartStores.count, 1)
        XCTAssertTrue(backend.chartStores.first?.value === other)
    }

    func testPeopleOfTheFolderPagesGetTheirPictures() throws {
        let run = try sample(), engine = TelegramEngine(account: run.account), avatars = ClientAvatars(run.labels, pictures: ClientPictures(run.account))
        let backend = LoomAppDataAccountBackend(engine: engine, hooks: LoomAppDataAccountHooks(avatars, sharing: ClientSampleFolderLinks(engine)))
        let club = ClientSampleChannels.club, mark = "peerStatus:\(club.id.toInt64())"
        XCTAssertNil(avatars.mark(mark))
        backend.present([club], for: LoomCall { _, _ in })
        XCTAssertNotNil(avatars.mark(mark))
        XCTAssertEqual(backend.hooks.avatarName(club.id), avatars.name(club))
        let star = [MessageTextEntity(range: 0 ..< 2, type: .CustomEmoji(stickerPack: nil, fileId: 7))], records = backend.hooks.entityRecords(star, [:])
        XCTAssertEqual(records, [["type": "customEmoji", "offset": 0, "length": 2, "fileId": "7"]])
        XCTAssertEqual(backend.hooks.textEntities("\u{1F31F}", records), star)
    }
}
