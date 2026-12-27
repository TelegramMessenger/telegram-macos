@_spi(QRCode) @testable import PlatformServices
import TelegramRust

struct QRCodeMessage {
    let text: String
    let bytes: [UInt8]

    fileprivate init?(_ answer: TelegramRustAnswer) {
        var answer = QRCodeAnswer(answer)
        guard let code = answer.code() else { return nil }
        (text, bytes) = (code.text, [UInt8](code.bytes))
    }

    init?(_ data: [UInt8], version: Int) { self.init(telegram_qr_message(UInt64(version), data, data.count)) }
}

extension QRCodeVersion {
    func message(in modules: [Bool]) -> QRCodeMessage? {
        QRCodeMessage(telegram_qr_modules(UInt64(number), modules.map { $0 ? 1 : 0 }, modules.count))
    }
}

extension QRCodeCorrection {
    static func corrected(_ block: [UInt8], checkLength: Int, maximumErrors: Int) -> [UInt8]? {
        telegram_qr_corrected(UInt64(maximumErrors << 8 | checkLength), block, block.count).bytes
    }
}

struct QRCodePicture {
    let gray: Range<UInt64>

    static func levels(of image: PlatformImage) -> [QRCodePicture] {
        var answer = QRCodeAnswer(PortableQRCodeReading.withPicture(of: image) { telegram_qr_levels($0, [], 0) }), levels: [QRCodePicture] = []
        while let size = answer.number() { levels.append(QRCodePicture(gray: 0 ..< size)) }
        return levels
    }
}
