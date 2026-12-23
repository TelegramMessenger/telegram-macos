import AppKit
import FeatureNavigation
import Foundation
import ImageDecodeServer
import ImageDecodeXPC
import InputDataUI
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

final class PeerInfoAvatarUploadTests: XCTestCase {
    func testGroupAndChannelVideoPreparationProgressAndCancellation() {
        let peer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(4))
        let group = testGroupArgs(peerId: peer)
        let channel = testChannelArgs(peerId: peer)
        checkVideoProgress(arguments: group, upload: group.updateVideo) { ($0 as? PeerInfoManagedState)?.updatingPhotoState }
        checkVideoProgress(arguments: channel, upload: channel.updateVideo) { ($0 as? PeerInfoManagedState)?.updatingPhotoState }
    }

    func testUserVideoPreparationSeparatesSuggestionAndUploadState() {
        let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(54))
        let arguments = testUserArgs(peerId: peer)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let suggestions = ValuePipe<PeerInfoVideoAvatarState>()
        arguments.uploadContactAvatar(.video(suggestions.signal()), type: .suggest)
        suggestions.putNext(.start(thumb: path))
        XCTAssertNotNil((arguments.state as? UserInfoState)?.suggestingPhotoState)
        var notices: [String] = []
        arguments.pageNotice = { kind, _ in notices.append(kind) }
        suggestions.putNext(.error)
        XCTAssertNil((arguments.state as? UserInfoState)?.suggestingPhotoState)
        XCTAssertEqual(notices, ["error"])
        arguments.uploadContactAvatar(.video(suggestions.signal()), type: .suggest)
        suggestions.putNext(.start(thumb: path))

        let prepared = expectation(description: "prepared")
        let progressed = expectation(description: "progressed")
        let cleared = expectation(description: "cleared")
        var observedPreview = false
        let watch = (arguments.statePromise |> deliverOnMainQueue).start(next: { state in
            if let preview = (state as? UserInfoState)?.updatingPhotoState {
                if !observedPreview { observedPreview = true; prepared.fulfill() }
                if abs(preview.progress - 0.12) < 0.0001 { progressed.fulfill() }
            } else if observedPreview {
                cleared.fulfill()
            }
        })
        defer { watch.dispose() }
        let uploads = ValuePipe<PeerInfoVideoAvatarState>()
        arguments.uploadContactAvatar(.video(uploads.signal()), type: .set)
        uploads.putNext(.start(thumb: path)); wait(for: [prepared], timeout: 5)
        uploads.putNext(.progress(0.6)); wait(for: [progressed], timeout: 5)
        uploads.putNext(.error); wait(for: [cleared], timeout: 5)
        XCTAssertNotNil((arguments.state as? UserInfoState)?.suggestingPhotoState)
    }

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
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let service = ImageDecodeService()
        service.requiresSandbox = false
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let (decoder, endpoint) = (ImageDecodeClient.shared, listener.endpoint)
        ImageDecodeClient.install(ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) })
        defer { ImageDecodeClient.install(decoder); service.invalidateAll(); listener.invalidate() }
        let opened = expectation(description: "The dropped photo opens in the editor")
        let editor = testUserArgs(context: AvatarEditorTestContext { opened.fulfill() }, peerId: peer)
        editor.updateContactPhoto(try XCTUnwrap(rep.cgImage), event: nil, type: .set)
        withExtendedLifetime(editor) { wait(for: [opened], timeout: 5) }
        XCTAssertEqual(selected, 4)
    }

    private func checkVideoProgress(arguments: PeerInfoArguments<EntryTestContext>, upload: (Signal<PeerInfoVideoAvatarState, NoError>) -> Void, state: @escaping (PeerInfoState) -> PeerInfoUpdatingPhotoState?) {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let source = ValuePipe<PeerInfoVideoAvatarState>()
        let started = expectation(description: "started"); started.assertForOverFulfill = false
        let progressed = expectation(description: "progressed")
        var analyticsEvents = 0
        arguments.manageStep = { if case .changePhoto = $0 { analyticsEvents += 1 } }
        let watch = (arguments.statePromise |> deliverOnMainQueue).start(next: { value in
            guard let value = state(value) else { return }
            if value.progress == 0 { started.fulfill() }
            if value.progress == 0.1 { progressed.fulfill() }
        })
        defer { watch.dispose() }
        let disposed = expectation(description: "cancelled")
        upload(Signal { subscriber in
            let request = source.signal().start(next: { subscriber.putNext($0) })
            return ActionDisposable { request.dispose(); disposed.fulfill() }
        })
        source.putNext(.start(thumb: path)); wait(for: [started], timeout: 5)
        source.putNext(.progress(0.5)); wait(for: [progressed], timeout: 5)
        XCTAssertEqual(analyticsEvents, 1)
        let preview = state(arguments.state)
        XCTAssertEqual(preview?.progress, 0.1)
        preview?.cancel()
        wait(for: [disposed], timeout: 5)
        XCTAssertNil(state(arguments.state))
        arguments.manageStep = nil
    }
}
