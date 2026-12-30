import ChatCore
import Foundation
import InAppSettings
@testable import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import Strings
import TelegramCore
import TelegramMediaResources
@testable import TelegramStart
import TelegramTheme
import TelegramUtils
import XCTest

extension AccountMediaTests {
    func testTheSendWindowSendsItsPhotosInTheSizeThatWasChosenLast() throws {
        try needs("ImageDecodeService")
        let usual = (DeviceSettings.sendLargePhotos, DeviceSettings.isNeedCollage), photos = try [(2800, 300), (1000, 120)].map { width, height in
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
            DeviceSettings.sendLargePhotos(usual.0)
            DeviceSettings.isNeedCollage = usual.1
            setMimeTypesFileURL(nil)
            photos.forEach { try? FileManager.default.removeItem(at: $0) }
        }
        for (count, isAlbum, isLarge, steps, expected) in [
            (2, true, false, ["pick"], ["2560 made again", "1000"]), (2, true, true, ["pick"], ["1280 made again", "1000"]), (2, true, false, ["pick", "pick"], ["1280", "1000"]),
            (1, false, true, [], ["2560"]), (1, false, false, [], ["1280"]), (2, false, false, ["move", "pick"], ["1000", "2560 made again"]),
            (1, false, false, ["pick", "send", "edit"], []), (1, false, false, ["pick", "send", "close"], []),
        ] {
            DeviceSettings.sendLargePhotos(isLarge)
            DeviceSettings.isNeedCollage = isAlbum
            let chat = ChatInteraction(chatLocation: .peer(Self.friend), context: context), name = "\(count) \(isAlbum) \(isLarge) \(steps)"
            _ = chat.appendText("typed before")
            var sent: [(media: [EngineRawMedia], text: String)] = []
            chat.sendMedias = { media, caption, _, apart, _, _, _, _, _ in sent.append((media, (apart ?? caption).inputText)) }
            let modal = try XCTUnwrap(LoomScreens.present("media.preview_sender", context: context, state: ["asMedia": true], native: ["urls": Array(photos.prefix(count)), "interaction": chat])), screen = modal.screen
            defer { LoomDocumentModal.presented.forEach { $0.close() } }
            func field(_ name: String, of value: Value?) -> Value? {
                guard case let .record(fields)? = value else { return nil }
                return fields[name]
            }
            func session(_ name: String) -> Value? { field(name, of: screen.loomView?.runtime.value(of: "session")) }
            func rowsWhenReady() -> [Value] {
                XCTAssertTrue(AccountPageTestCase.wait { session("ready")?.isTruthy == true && session("isPreparing")?.isTruthy != true }, name)
                XCTAssertEqual(session("rows")?.text.contains(isAlbum ? "photoSide: 2800" : "pixelWidth: 2800"), true, name)
                return session("rows")?.asList ?? []
            }
            let keys = rowsWhenReady().compactMap { field("key", of: $0) }, started = Date()
            window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, characters: "z", charactersIgnoringModifiers: "z", keyPress: KeyboardKey.Z.rawValue, modifiers: .meta, location: .zero))
            for step in steps + (expected.isEmpty ? [] : ["send", "send"]) {
                switch step {
                case "pick": screen.handle("optionPicked", [.string("largePhotos")])
                case "move": screen.handle("albumMove", [keys[0], keys[1]])
                case "edit": screen.handle("edit", [keys[0]])
                case "close": modal.close()
                default: screen.handle("send", [.bool(false), .string(""), .null, .string("sendControl")])
                }
                if step == "move" { _ = rowsWhenReady() }
            }
            if steps.last == "edit" { XCTAssertTrue(AccountPageTestCase.wait { LoomDocumentModal.presented.count > 1 }, name) }
            _ = Self.wait(expected.isEmpty ? 3 : 60) { !sent.isEmpty }
            _ = Self.wait(0.5) { sent.count > 1 }
            XCTAssertEqual(try sent.map { try $0.media.map { media in
                let photo = try XCTUnwrap(largestImageRepresentation(XCTUnwrap(media as? TelegramMediaImage).representations)), file = try XCTUnwrap(photo.resource as? LocalFileReferenceMediaResource).localFilePath
                let made = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: file)[.modificationDate] as? Date)
                return "\(photo.dimensions.width)" + (made > started ? " made again" : "")
            } }, expected.isEmpty ? [] : [expected], name)
            XCTAssertEqual(sent.map(\.text), expected.isEmpty ? [] : ["typed before"], name)
        }
    }
}
