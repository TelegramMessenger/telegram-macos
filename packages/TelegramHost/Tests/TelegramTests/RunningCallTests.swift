import AppWiring
import ChatCore
import HiddenChats
import LoomUI
import PlatformServices
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramMedia
@testable import TelegramStart
import ThemeTestSupport
import XCTest

final class RunningCallTests: AccountPageTestCase {
    private static var start: TelegramStart?
    private let windows = ShownWindows()
    private var shown: [LoomPresentedWindow] { windows.shown.filter { $0 !== Self.start?.window } }
    private var bars: [AnyObject?] { StartContext.current.map { [$0.bindings.rootNavigation().headerOwners[.call], $0.bindings.rootNavigation().headerOwners[.audio]] } ?? [] }
    private var hasBar: Bool { bars.first.map { $0 != nil } ?? false }
    private var hasPlayer: Bool { bars.last.map { $0 != nil } ?? false }

    func testACallAndThePlayerStayWhenTheAccountChanges() throws {
        guard ProcessInfo.processInfo.environment["TELEGRAM_TEST_ALONE"] != nil else { return try runAlone("testACallAndThePlayerStayWhenTheAccountChanges") }
        let usual = Platform.current, presenter = LoomPresentedWindow.presenter, folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
        defer {
            Platform.install(usual)
            LoomPresentedWindow.presenter = presenter
            try? FileManager.default.removeItem(at: folder)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Platform.install(Platform.headless(capturePermissions: HeadlessCapturePermissions(statuses: [.audio: .granted])))
        LoomPictureBackends.current = BlankInkBackend()
        let start = try TelegramStart(folder: folder.appendingPathComponent("root"), size: TelegramStart.size, warn: { _ in })
        Self.start = start
        start.start(sample: folder.path)
        XCTAssertTrue(Self.wait { StartContext.current != nil })
        let context = try XCTUnwrap(StartContext.current), shared = context.sharedContext, first = context.account.id
        LoomPresentedWindow.presenter = windows

        let sound = APSingleWrapper(resource: LocalFileMediaResource(fileId: 9_002), name: "Sound", performer: nil, duration: 1, id: "sound")
        let music = APSingleResourceController(context: context, wrapper: sound, streamable: false)
        music.show()
        music.start()
        XCTAssertTrue(Self.wait { shared.getAudioPlayer()?.state.status == .playing })
        (Platform.current.captureDevices as? HeadlessCaptureDevices)?.microphones = [HeadlessMicrophoneInput(uniqueID: "microphone")]
        let starting = ChatNavigationHooks.startPhoneCall(context, AccountMediaTests.friend, false)
        defer { starting.dispose() }
        XCTAssertTrue(Self.wait { shared.hasActiveCall && shown.count == 1 && hasBar })
        let call = try XCTUnwrap(shared.getCrossAccountCallSession())
        XCTAssertTrue(hasPlayer)
        XCTAssertEqual(shared.getAudioPlayer()?.state.status, .paused)
        shared.removeCall(call)
        XCTAssertTrue(Self.wait { shared.getAudioPlayer()?.state.status == .playing })
        shared.showCall(with: call)
        XCTAssertTrue(Self.wait { shared.getAudioPlayer()?.state.status == .paused && hasBar })

        shared.beginNewAuth(testingEnvironment: true)
        let second = try XCTUnwrap(value(shared.openAccounts.signIns) { $0 != nil } ?? nil).account
        signIn(7_770_009, to: second, of: shared.accountManager)
        XCTAssertTrue(Self.wait { StartContext.current?.account.id == second.id })
        XCTAssertTrue(shared.getCrossAccountCallSession() === call)
        XCTAssertTrue(hasBar)
        XCTAssertTrue(hasPlayer)
        XCTAssertEqual(shown.map(\.title), ["Alice Cooper"])

        _ = logoutFromAccount(id: first, accountManager: shared.accountManager, alreadyLoggedOutRemotely: true).start()
        XCTAssertTrue(Self.wait { !shared.hasActiveCall && shown.isEmpty && !hasBar && shared.getAudioPlayer() == nil && !hasPlayer })
        XCTAssertTrue(Self.wait { !HiddenChatsContext.all().contains { $0.accountId == first } })
    }
}
