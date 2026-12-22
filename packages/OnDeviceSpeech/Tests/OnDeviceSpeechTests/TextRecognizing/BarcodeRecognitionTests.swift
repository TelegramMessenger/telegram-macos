import XCTest
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftSignalKit
@testable import LoomAppKit
@testable import OnDeviceSpeech

func makeCanvas(_ size: CGSize, draw: (CGContext) -> Void) -> CGImage {
    let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(context)
    return context.makeImage()!
}

func makeQRCode(_ payload: String, side: CGFloat) -> CGImage {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = payload.data(using: .utf8)!
    filter.correctionLevel = "M"
    let output = filter.outputImage!
    let scale = side / output.extent.width
    let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    return CIContext().createCGImage(scaled, from: scaled.extent)!
}

func drawQRCode(_ code: CGImage, in context: CGContext, center: CGPoint, rotation: CGFloat = 0) {
    context.saveGState()
    context.translateBy(x: center.x, y: center.y)
    context.rotate(by: rotation)
    let side = CGFloat(code.width)
    let quiet: CGFloat = side * 0.12
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: -side / 2 - quiet, y: -side / 2 - quiet, width: side + quiet * 2, height: side + quiet * 2))
    context.interpolationQuality = .none
    context.draw(code, in: CGRect(x: -side / 2, y: -side / 2, width: side, height: side))
    context.restoreGState()
}

func photoBackground(_ context: CGContext, _ size: CGSize) {
    let colors = [CGColor(srgbRed: 0.85, green: 0.64, blue: 0.25, alpha: 1), CGColor(srgbRed: 0.18, green: 0.43, blue: 0.56, alpha: 1)] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
}

func recognizeSync(_ image: CGImage, timeout: TimeInterval = 30) -> TextRecognizing.Result? {
    _ = RecognitionServiceBootstrap.installed
    let done = DispatchSemaphore(value: 0)
    var finished: TextRecognizing.Result?
    let disposable = TextRecognizing.recognize(image, postbox: nil, stableId: nil).start(next: { result in
        if case .finish = result {
            finished = result
        }
    }, error: { _ in
        done.signal()
    }, completed: {
        done.signal()
    })
    _ = done.wait(timeout: .now() + timeout)
    disposable.dispose()
    return finished
}

final class BarcodeRecognitionTests: XCTestCase {

    func testFindsQRCodeWithPayloadAndPosition() {
        let size = CGSize(width: 1200, height: 900)
        let code = makeQRCode("https://t.me/telegram", side: 240)
        let image = makeCanvas(size) { context in
            photoBackground(context, size)
            drawQRCode(code, in: context, center: CGPoint(x: 900, y: 300))
        }

        guard let result = recognizeSync(image) else { return XCTFail("no result") }
        XCTAssertEqual(result.barcodes.count, 1)
        guard let barcode = result.barcodes.first else { return }
        XCTAssertEqual(barcode.payload, "https://t.me/telegram"); XCTAssertEqual(barcode.link, "https://t.me/telegram")

        let xs = [barcode.topLeft.x, barcode.topRight.x, barcode.bottomLeft.x, barcode.bottomRight.x].map { $0 * size.width }
        let ys = [barcode.topLeft.y, barcode.topRight.y, barcode.bottomLeft.y, barcode.bottomRight.y].map { $0 * size.height }
        XCTAssertEqual((xs.min()! + xs.max()!) / 2, 900, accuracy: 12); XCTAssertEqual((ys.min()! + ys.max()!) / 2, 300, accuracy: 12); XCTAssertEqual(xs.max()! - xs.min()!, 240, accuracy: 24)
    }

    func testFindsRotatedQRCode() {
        let size = CGSize(width: 1000, height: 1000)
        let code = makeQRCode("tg://resolve?domain=durov", side: 260)
        let image = makeCanvas(size) { context in
            photoBackground(context, size)
            drawQRCode(code, in: context, center: CGPoint(x: 500, y: 520), rotation: .pi / 9)
        }

        guard let barcode = recognizeSync(image)?.barcodes.first else { return XCTFail("no barcode") }
        XCTAssertEqual(barcode.payload, "tg://resolve?domain=durov")
        let angle = atan2((barcode.topRight.y - barcode.topLeft.y) * size.height, (barcode.topRight.x - barcode.topLeft.x) * size.width)
        XCTAssertEqual(angle, .pi / 9, accuracy: 0.08)
    }

    func testPhotoWithoutQRCodeHasNoBarcodes() {
        let size = CGSize(width: 800, height: 600)
        let image = makeCanvas(size) { context in
            photoBackground(context, size)
        }
        guard let result = recognizeSync(image) else { return XCTFail("no result") }
        XCTAssertTrue(result.barcodes.isEmpty)
    }

    func testLinkClassification() {
        func link(_ payload: String) -> String? {
            return TextRecognizing.Result.Barcode(payload: payload, topLeft: .zero, topRight: .zero, bottomLeft: .zero, bottomRight: .zero).link
        }
        XCTAssertEqual(link("https://telegram.org/"), "https://telegram.org/"); XCTAssertEqual(link("  https://t.me/durov\n"), "https://t.me/durov")
        XCTAssertEqual(link("tg://login?token=abc"), "tg://login?token=abc"); XCTAssertEqual(link("ton://transfer/EQ123"), "ton://transfer/EQ123")
        XCTAssertTrue((["http://t.me/durov", "https://t.me/durov"] as [String?]).contains(link("t.me/durov")), "a bare domain becomes a web link with the scheme NSDataDetector picks")
        XCTAssertNil(link("WIFI:S:Home;T:WPA;P:secret;;")); XCTAssertNil(link("Hello, visit telegram.org today")); XCTAssertNil(link("4006381333931")); XCTAssertNil(link("javascript:alert(1)"))
    }

    func testStoredCoordinatesKeepFloatPrecisionAndRejectInvalidText() throws {
        let tenth = CGFloat(Float("0.1")!)
        let point = try JSONDecoder().decode(TextRecognizing.Point.self, from: Data(#"{"_x":"0.1","_y":"nope"}"#.utf8)); let size = try JSONDecoder().decode(TextRecognizing.Size.self, from: Data(#"{"_width":"0.1","_height":"nope"}"#.utf8))
        XCTAssertEqual(point.x, tenth); XCTAssertNotEqual(point.x, 0.1); XCTAssertEqual(point.y, 0); XCTAssertEqual(size.width, tenth); XCTAssertEqual(size.height, 0)
        let detectedJSON = #"{"text":"hi","language":"en","_topLeft":{"_x":"0.1","_y":"0.2"},"_topRight":{"_x":"0.8","_y":"0.2"},"_bottomLeft":{"_x":"0.1","_y":"nope"},"_bottomRight":{"_x":"0.8","_y":"0.9"},"_boundingBox":{"origin":{"_x":"0.1","_y":"0.2"},"size":{"_width":"0.7","_height":"0.1"}}}"#
        let again = try JSONDecoder().decode(TextRecognizing.Result.Detected.self, from: JSONEncoder().encode(JSONDecoder().decode(TextRecognizing.Result.Detected.self, from: Data(detectedJSON.utf8))))
        let topLeft = CGPoint(x: tenth, y: CGFloat(Float("0.2")!)), topRight = CGPoint(x: CGFloat(Float("0.8")!), y: CGFloat(Float("0.2")!)), bottomLeft = CGPoint(x: tenth, y: 0), bottomRight = CGPoint(x: CGFloat(Float("0.8")!), y: CGFloat(Float("0.9")!))
        XCTAssertEqual(again.text, "hi"); XCTAssertEqual(again.language, "en"); XCTAssertEqual(again.topLeft, topLeft); XCTAssertEqual(again.topRight, topRight); XCTAssertEqual(again.bottomLeft, bottomLeft); XCTAssertEqual(again.bottomRight, bottomRight); XCTAssertEqual(again.boundingBox, CGRect(origin: topLeft, size: CGSize(width: CGFloat(Float("0.7")!), height: tenth)))
        let decoded = try JSONDecoder().decode(TextRecognizing.Result.Barcode.self, from: JSONEncoder().encode(TextRecognizing.Result.Barcode(payload: "https://t.me/telegram", topLeft: topLeft, topRight: topRight, bottomLeft: bottomLeft, bottomRight: bottomRight)))
        XCTAssertEqual(decoded.payload, "https://t.me/telegram"); XCTAssertEqual(decoded.topLeft, topLeft); XCTAssertEqual(decoded.topRight, topRight); XCTAssertEqual(decoded.bottomLeft, bottomLeft); XCTAssertEqual(decoded.bottomRight, bottomRight)
    }
}
