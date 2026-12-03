import Cocoa
import XCTest
import SwiftSignalKit
@testable import TGUIKit
@testable import LoomNative

final class ImageDecodePreparationTests: XCTestCase {
    override func setUp() { TGUIKitTestBootstrap.install() }

    private func arguments(width: CGFloat = 20) -> TransformImageArguments {
        TransformImageArguments(corners: .init(), imageSize: CGSize(width: width, height: 20), boundingSize: CGSize(width: width, height: 20), intrinsicInsets: .init(), scale: 1)
    }

    func testPendingPreparationDoesNotOccupyRenderingWorkers() {
        var completions: [() -> Void] = []
        let pending = (0 ..< 30).map { _ -> TransformImageView in
            let view = TransformImageView()
            let data = ImageDataTransformation(prepare: { _, _, completion in completions.append(completion) })
            view.setSignal(.single(data))
            view.set(arguments: arguments())
            return view
        }
        XCTAssertEqual(completions.count, 30)
        let rendered = expectation(description: "unrelated render")
        let ready = TransformImageView()
        ready.setSignal(.single(ImageDataTransformation(execute: { _, _ in
            XCTAssertFalse(Thread.isMainThread)
            rendered.fulfill()
            return nil
        })))
        ready.set(arguments: arguments())
        wait(for: [rendered], timeout: 2)
        pending.forEach { $0.dispose() }
        completions.forEach { $0() }
        ready.dispose()
    }

    func testSupersededPreparationCannotPublishOldArguments() {
        let view = TransformImageView()
        var completions: [() -> Void] = []
        let rendered = expectation(description: "latest arguments")
        let obsolete = expectation(description: "obsolete arguments")
        obsolete.isInverted = true
        view.setSignal(.single(ImageDataTransformation(prepare: { _, _, completion in
            completions.append(completion)
        }, execute: { arguments, _ in
            if arguments.boundingSize.width == 40 { rendered.fulfill() } else { obsolete.fulfill() }
            return nil
        })))
        view.set(arguments: arguments())
        view.set(arguments: arguments(width: 40))
        XCTAssertEqual(completions.count, 2)
        completions[1]()
        completions[0]()
        wait(for: [rendered, obsolete], timeout: 0.2)
        view.dispose()
    }
}
