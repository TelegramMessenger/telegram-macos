import FeatureNavigation
import Foundation
import ImageDecodeServer
import ImageDecodeXPC
@testable import InputDataUI
import LoomAppKit; import Colors
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import PeerInfoUI

private final class AvatarEditorTestContext: EntryTestContext, LoomUIContextProviding {
    private let opened: () -> Void
    init(opened: @escaping () -> Void) { self.opened = opened; super.init() }
    var loomUI: LoomUIEnvironment { opened(); return testLightEnvironment() }
}

final class PeerInfoAvatarUploadWindowTests: XCTestCase {
    func testManagedAndUserPhotoPickersUseNativeFileFallback() throws {
        let panel = FeatureFilePanelsHooks.presentFilePanel
        let window = Window(contentRect: .zero, styleMask: [], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let context = EntryTestContext(window: window)
        let peer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(55))
        var selected = 0
        FeatureFilePanelsHooks.presentFilePanel = { _, _, _, suppliedWindow, _, _, _, callback in XCTAssertTrue(suppliedWindow === window); selected += 1; callback(nil) }
        defer { FeatureFilePanelsHooks.presentFilePanel = panel }
        testGroupArgs(context: context, peerId: peer).selectAvatar(nil, event: nil)
        testChannelArgs(context: context, peerId: peer).selectAvatar(nil, event: nil)
        let user = testUserArgs(context: context, peerId: peer)
        user.updateContactPhoto(nil, event: nil, type: .suggest)
        user.updateContactPhoto(nil, event: nil, type: .set)
        XCTAssertEqual(selected, 4)
        let service = ImageDecodeService.headless(), decoder = ImageDecodeClient.shared, id = "avatar.editimage"
        ImageDecodeClient.install(ImageDecodeClient { service })
        LoomScreenIndex.added[id] = LoomScreenEntry(source: .source("Rect()"), header: LoomScreenHeader(id: id))
        defer { (LoomScreenIndex.added[id], _) = (nil, ImageDecodeClient.install(decoder)) }
        let opened = expectation(description: "The dropped photo opens in the editor")
        let editor = testUserArgs(context: AvatarEditorTestContext { opened.fulfill() }, peerId: peer)
        editor.updateContactPhoto(try XCTUnwrap(PlatformImage.empty.cgImage), event: nil, type: .set)
        withExtendedLifetime(editor) { wait(for: [opened], timeout: 5) }
        XCTAssertEqual(selected, 4)
    }
}
