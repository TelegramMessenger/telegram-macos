import Foundation
import TelegramRust

public enum ImageDecodePDFStreamScan {
    public static let hiddenFilter = "FilteX"

    public static func hidesFilter(in data: Data) -> Bool {
        let input = Array(data)
        var none: [UInt8] = []
        return telegram_images_pdf_hides_filter(0, input, input.count, &none, 0) == TELEGRAM_RUST_DONE
    }
}
