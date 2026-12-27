import TelegramRust

public enum HEIFBitstream {
    public static func holdsOnePicture(isAV1: Bool, configuration: [UInt8], data: [UInt8]) -> Bool {
        var none: [UInt8] = []
        if isAV1 {
            return telegram_images_heif_bitstream(1 << 63, data, data.count, &none, 0) == TELEGRAM_RUST_DONE
        }
        guard configuration.count >= 0 else { return false }
        var joined = [UInt8]()
        joined.reserveCapacity(configuration.count + data.count)
        joined.append(contentsOf: configuration)
        joined.append(contentsOf: data)
        return telegram_images_heif_bitstream(UInt64(configuration.count), joined, joined.count, &none, 0) == TELEGRAM_RUST_DONE
    }
}
