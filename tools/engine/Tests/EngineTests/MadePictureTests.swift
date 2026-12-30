import Foundation
@testable import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class MadePictureTests: FolderTests {
    func testAPictureMadeWhileTheEngineIsStillAskingForItArrives() {
        TempBox.initializeShared(basePath: root.path + "-tempbox", processType: "tests", launchSpecificId: 1)
        let box = MediaBox(basePath: root.path, isMainProcess: true)
        let made = Signal<CachedMediaResourceRepresentationResult, NoError> { [root] subscriber in
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                let path = root.path + "/" + UUID().uuidString
                _ = FileManager.default.createFile(atPath: path, contents: Data([7]))
                subscriber.putNext(.temporaryPath(path))
                subscriber.putCompletion()
                done.signal()
            }
            done.wait()
            return EmptyDisposable
        }
        box.fetchCachedResourceRepresentation = { _, _ in made }
        for turn in 0 ..< 20 {
            let shown = expectation(description: "shown \(turn)"), custom = expectation(description: "custom \(turn)")
            let asked = box.cachedResourceRepresentation(LocalFileMediaResource(fileId: Int64(turn)), representation: Small(), complete: true).start(next: { if $0.complete { shown.fulfill() } })
            let other = box.customResourceData(id: "custom-\(turn)", baseResourceId: nil, pathExtension: nil, complete: true, fetch: { Signal<Void, NoError>.single(Void()) |> mapToSignal { _ in made } }, keepDuration: .general, attemptSynchronously: false)
                .start(next: { if $0.complete { custom.fulfill() } })
            let arrived = XCTWaiter().wait(for: [shown, custom], timeout: 5)
            asked.dispose()
            other.dispose()
            guard arrived == .completed else { return XCTFail("lost at turn \(turn)") }
        }
        box.dataQueue.sync {}
    }
}
