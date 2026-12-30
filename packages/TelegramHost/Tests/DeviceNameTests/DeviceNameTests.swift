import ApiCredentials
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
@testable import TelegramStart
import XCTest

final class DeviceNameTests: XCTestCase {
    private static var openLogger: Logger?
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("device-name-" + UUID().uuidString)
    private let previousFolder = ApiEnvironment.ownFolder, system = Platform.current.application.deviceModelName

    override func tearDown() {
        (ApiEnvironment.ownFolder, Self.openLogger) = (previousFolder, Logger.shared)
        try? FileManager.default.removeItem(at: folder)
    }

    private func name(_ network: Network) -> String? { network.context.apiEnvironment.deviceModel }
    private func state(_ shared: StartShared, _ isReady: @escaping (OpenAccounts.State) -> Bool) throws -> OpenAccounts.State {
        let ready = expectation(description: "the accounts are open")
        var found: OpenAccounts.State?
        let states = (shared.activeAccounts |> deliverOnMainQueue).start(next: { state in
            guard found == nil, isReady(state) else { return }
            found = state
            ready.fulfill()
        })
        defer { states.dispose() }
        wait(for: [ready], timeout: 60)
        return try XCTUnwrap(found)
    }

    func testEveryConnectionGetsTheChosenName() throws {
        ApiEnvironment.ownFolder = folder
        ApiEnvironment.customDeviceModel = "Work laptop"
        let opened = try StartFolder(folder, warn: { _ in }), shared = try StartAccounts.open(opened, encryption: XCTUnwrap(opened.encryption), usesTestServers: true)
        shared.openAccounts.start()
        let auth = try XCTUnwrap(state(shared) { $0.currentAuth != nil }.currentAuth)
        XCTAssertEqual(name(auth.network), "Work laptop")

        ApiEnvironment.customDeviceModel = "Studio"
        XCTAssertEqual(name(auth.network), "Studio")

        ApiEnvironment.customDeviceModel = nil
        XCTAssertFalse(system.isEmpty)
        XCTAssertEqual([name(auth.network), ApiEnvironment.deviceModel], [system, system])

        OfflineAccountSeed.run(folder.path, account: auth, accounts: shared.openAccounts, accountManager: shared.accountManager, folder: folder.path)
        _ = try state(shared) { $0.primary != nil }
        ApiEnvironment.customDeviceModel = "Studio"
        shared.beginNewAuth(testingEnvironment: true)
        let both = try state(shared) { $0.primary != nil && $0.currentAuth != nil }, networks = [both.primary?.network, both.currentAuth?.network]
        XCTAssertEqual(networks.map { $0.flatMap(name) }, ["Studio", "Studio"])

        ApiEnvironment.customDeviceModel = "Work laptop"
        XCTAssertEqual(networks.map { $0.flatMap(name) }, ["Work laptop", "Work laptop"])

        let boxes = [auth.postbox, both.primary?.postbox, both.currentAuth?.postbox].compactMap { $0?.mediaBox } + [shared.accountManager.mediaBox]
        let written = expectation(description: "the folder is no longer being written")
        let request = combineLatest(boxes.map { combineLatest($0.storageBox.all(), $0.cacheStorageBox.all()) }).start(completed: { written.fulfill() })
        defer { request.dispose() }
        wait(for: [written], timeout: 60)
    }
}
