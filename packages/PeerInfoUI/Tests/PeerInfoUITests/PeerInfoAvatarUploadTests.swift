import FeatureNavigation
import Foundation
@testable import InputDataUI
import Colors
import LoomUI
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import PeerInfoUI

final class PeerInfoAvatarUploadTests: XCTestCase {
    func testGroupAndChannelVideoPreparationProgressAndCancellation() {
        let peer = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(4))
        for arguments: PeerInfoManagedArguments<EntryTestContext> in [testGroupArgs(peerId: peer), testChannelArgs(peerId: peer)] { checkVideoProgress(arguments) }
    }

    func testUserVideoPreparationSeparatesSuggestionAndUploadState() {
        let peer = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(54))
        let arguments = testUserArgs(peerId: peer)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let suggestions = ValuePipe<VideoAvatarState>()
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
        let uploads = ValuePipe<VideoAvatarState>()
        arguments.uploadContactAvatar(.video(uploads.signal()), type: .set)
        uploads.putNext(.start(thumb: path)); wait(for: [prepared], timeout: 5)
        uploads.putNext(.progress(0.6)); wait(for: [progressed], timeout: 5)
        uploads.putNext(.error); wait(for: [cleared], timeout: 5)
        XCTAssertEqual(notices, ["error", "error"])
        XCTAssertNotNil((arguments.state as? UserInfoState)?.suggestingPhotoState)
    }

    func testRefusedGroupAndChannelPhotoIsReported() {
        let peer = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(4))
        for arguments: PeerInfoManagedArguments<EntryTestContext> in [testGroupArgs(peerId: peer), testChannelArgs(peerId: peer)] {
            let reported = expectation(description: "reported")
            var notices: [String] = []
            arguments.pageNotice = { kind, _ in notices.append(kind); reported.fulfill() }
            let source = ValuePipe<VideoAvatarState>()
            arguments.updateVideo(source.signal())
            source.putNext(.error)
            wait(for: [reported], timeout: 5)
            XCTAssertEqual(notices, ["error"])
        }
    }

    private func checkVideoProgress(_ arguments: PeerInfoManagedArguments<EntryTestContext>) {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let source = ValuePipe<VideoAvatarState>()
        let started = expectation(description: "started"); started.assertForOverFulfill = false
        let progressed = expectation(description: "progressed")
        var analyticsEvents = 0
        arguments.manageStep = { if case .changePhoto = $0 { analyticsEvents += 1 } }
        let watch = (arguments.statePromise |> deliverOnMainQueue).start(next: { value in
            guard let value = (value as? PeerInfoManagedState)?.updatingPhotoState else { return }
            if value.progress == 0 { started.fulfill() }
            if value.progress == 0.1 { progressed.fulfill() }
        })
        defer { watch.dispose() }
        let disposed = expectation(description: "cancelled")
        arguments.updateVideo(Signal { subscriber in
            let request = source.signal().start(next: { subscriber.putNext($0) })
            return ActionDisposable { request.dispose(); disposed.fulfill() }
        })
        source.putNext(.start(thumb: path)); wait(for: [started], timeout: 5)
        source.putNext(.progress(0.5)); wait(for: [progressed], timeout: 5)
        XCTAssertEqual(analyticsEvents, 1)
        let preview = (arguments.state as? PeerInfoManagedState)?.updatingPhotoState
        XCTAssertEqual(preview?.progress, 0.1)
        preview?.cancel()
        wait(for: [disposed], timeout: 5)
        XCTAssertNil((arguments.state as? PeerInfoManagedState)?.updatingPhotoState)
        arguments.manageStep = nil
    }
}
