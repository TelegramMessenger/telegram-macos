import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class LateSkinTests: XCTestCase {
    func testAnOpenProfileTakesTheLookOfASkinThatIsReadyLater() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let page = root.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/peer.info.page.loom")
        let skin = root.deletingLastPathComponent().appendingPathComponent("skins/tdesktop/components/ProfileIdentityAlignment.loom")
        let libraries = LoomTelegramLibraries.registry()
        let documents = try ["", String(contentsOf: skin, encoding: .utf8)].map { skin in
            try LoomCompiler.compile(String(contentsOf: page, encoding: .utf8), prelude: LoomCompiler.PreparedPrelude(LoomPrelude.telegram).appending(skin),
                                     libraries: libraries, modules: LoomScreenBuild.moduleFiles(root: page.deletingLastPathComponent()), sourceID: page.path)
        }
        let context = LoomUIContext(theme: .light, localize: { $0 })
        let view = LoomPlatformView.openPage(document: documents[0], context: context, frame: CGRect(x: 0, y: 0, width: 392, height: 600), trust: .app)
        view.install(libraries: libraries)
        XCTAssertEqual(view.runtime.value(of: "headerPresentation"), .bool(false))
        view.update(context: context, document: documents[1])
        view.updateNow()
        guard case .record(let look)? = view.runtime.value(of: "headerPresentation") else { return XCTFail("The profile kept the ordinary look") }
        XCTAssertEqual(look["actionInset"], .int(18))
        XCTAssertEqual(view.runtime.value(of: "avatarPullEnabled"), .bool(false))
    }
}
