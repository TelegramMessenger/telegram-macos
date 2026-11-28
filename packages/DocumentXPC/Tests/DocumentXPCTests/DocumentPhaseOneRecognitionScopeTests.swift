import XCTest
import Foundation

final class DocumentPhaseOneRecognitionScopeTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path))
    }

    private func recognitionBody(_ source: String, name: String) throws -> String {
        let start = try XCTUnwrap(source.range(of: "public static func " + name + "("))
        let end = try XCTUnwrap(source.range(of: "        } |> runOn(queue)\n    }", range: start.upperBound ..< source.endIndex))
        return String(source[start.lowerBound ..< end.upperBound])
    }

    func testRecognitionAndSubjectLiftingHaveNoInProcessVision() throws {
        for path in ["packages/TextRecognizing/Sources/TextRecognizing/TextRecognizing.swift", "packages/TextRecognizing/Sources/TextRecognizing/SubjectLifting.swift"] {
            let current = try source(path)
            XCTAssertFalse(current.contains("import Vision"), path)
            XCTAssertNil(current.range(of: #"\bVN[A-Z]\w*"#, options: .regularExpression), path)
            XCTAssertFalse(current.contains("recognizeLocal"), path)
        }
        let lifting = try source("packages/TextRecognizing/Sources/TextRecognizing/SubjectLifting.swift")
        XCTAssertTrue(lifting.contains("documentClient.liftSubject(image: cgImage, point: point"))
        XCTAssertTrue(lifting.contains("request.cancel()"))
    }

    func testGalleryRecognizesEveryImageThroughTheService() throws {
        let gallery = try source("packages/GalleryUI/Sources/GalleryUI/GalleryRecognition.swift")
        XCTAssertFalse(gallery.contains("recognizeLocal"))
        XCTAssertTrue(gallery.contains("TextRecognizing.recognize(image._cgImage!, postbox: postbox, stableId: mediaId)"))
        XCTAssertTrue(gallery.contains("TextRecognizing.liftSubject(image, at: point)"))
    }

    func testExplicitAssistantRecognitionUsesTheService() throws {
        let hook = try source("Telegram-Mac/packages-integration/hooks/LocalAgentHooksInstall.swift")
        XCTAssertTrue(hook.contains("return TextRecognizing.recognize(cgImage, postbox: context.account.postbox, stableId: image.imageId, failsWhenUnavailable: true)"))
        XCTAssertFalse(hook.contains("recognizeLocal"))
    }

    func testReceivedRecognitionRemainsCancellableAndFreeOfNativeVisionCalls() throws {
        let current = try source("packages/TextRecognizing/Sources/TextRecognizing/TextRecognizing.swift")
        let body = try recognitionBody(current, name: "recognize")
        XCTAssertTrue(body.contains("documentClient.recognize"))
        XCTAssertTrue(body.contains("request.cancel()"))
        XCTAssertFalse(body.contains("VNImageRequestHandler"))
        XCTAssertFalse(body.contains(".wait("))
    }
}
