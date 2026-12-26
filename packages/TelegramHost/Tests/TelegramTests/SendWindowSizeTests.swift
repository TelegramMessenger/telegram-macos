import ChatCore
import Foundation
import InAppSettings
@testable import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import TelegramCore
import TelegramMediaResources
@testable import TelegramStart
import TelegramTheme
import TelegramUtils
import XCTest

extension AccountMediaTests {
    func testTheSendWindowSendsItsPhotosInTheSizeThatWasChosenLast() throws {
        try needs("ImageDecodeService")
        let wasLarge = FastSettings.sendLargePhotos, photos = try [(2800, 300), (1000, 120)].map { width, height in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg"), white = [UInt8](repeating: 255, count: width * height * 4)
            try XCTUnwrap(compressImageToJPEG(XCTUnwrap(LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: white)), quality: 0.5)).write(to: file)
            return file
        }
        setMimeTypesFileURL(URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../Resources/data/mime-types.txt").standardizedFileURL)
        StartTheme.install()
        let window = PortableWindow(size: CGSize(width: 1000, height: 900)), libraries = StartLibraries(Self.shared, window: window), environment = LoomUIEnvironment { libraries.context() }
        InputDataUIHooks.install(mainWindow: { window }, loomEnvironment: { _ in environment })
        let context = StartContext(Self.account, shared: Self.shared, window: window, environment: environment)
        defer {
            LoomDocumentModal.presented.forEach { $0.close() }
            FastSettings.sendLargePhotos(wasLarge)
            setMimeTypesFileURL(nil)
            photos.forEach { try? FileManager.default.removeItem(at: $0) }
        }
        for (count, isLarge, picks, expected) in [(2, false, 1, ["2560 made again", "1000"]), (2, true, 1, ["1280 made again", "1000"]), (2, false, 2, ["1280", "1000"]), (1, true, 0, ["2560"]), (1, false, 0, ["1280"])] {
            FastSettings.sendLargePhotos(isLarge)
            let chat = ChatInteraction(chatLocation: .peer(Self.friend), context: context)
            var sent: [[Media]] = []
            chat.sendMedias = { media, _, _, _, _, _, _, _, _ in sent.append(media) }
            let screen = try XCTUnwrap(LoomScreens.present("media.preview_sender", context: context, state: ["asMedia": true], native: ["urls": Array(photos.prefix(count)), "interaction": chat])).screen
            func session(_ name: String) -> Value? {
                guard case let .record(session)? = screen.loomView?.runtime.value(of: "session") else { return nil }
                return session[name]
            }
            XCTAssertTrue(AccountPageTestCase.wait { session("ready")?.isTruthy == true && session("isPreparing")?.isTruthy != true })
            XCTAssertEqual(session("rows")?.asList?.first?.text.contains("pixelWidth: 2800"), count == 1)
            let picked = Date()
            for _ in 0 ..< picks { screen.handle("optionPicked", [.string("largePhotos")]) }
            screen.handle("send", [.bool(false), .string(""), .null, .string("sendControl")])
            XCTAssertTrue(AccountPageTestCase.wait { !sent.isEmpty })
            _ = Self.wait(0.5) { sent.count > 1 }
            XCTAssertEqual(try sent.map { try $0.map { media in
                let photo = try XCTUnwrap(largestImageRepresentation(XCTUnwrap(media as? TelegramMediaImage).representations)), file = try XCTUnwrap(photo.resource as? LocalFileReferenceMediaResource).localFilePath
                let made = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: file)[.modificationDate] as? Date)
                return "\(photo.dimensions.width)" + (made > picked ? " made again" : "")
            } }, [expected], "\(isLarge) \(picks)")
        }
    }
}
