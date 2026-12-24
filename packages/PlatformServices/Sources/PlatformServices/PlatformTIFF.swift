import Foundation

enum PlatformTIFF {
    static func encode(width: Int, height: Int, pixels: PlatformPixels) -> Data? {
        guard width > 0, height > 0, width <= (16 << 20) / height,
              pixels.premultipliedRGBA.count == width * height * 4,
              let profile = PortableImageProfile.data(pixels.colorSpace) else { return nil }
        let count = 14
        let bits = 8 + 2 + 12 * count + 4
        let resolution = bits + 8
        let profileStart = resolution + 8
        let strip = profileStart + profile.count + profile.count % 2
        var header: [UInt8] = [77, 77, 0, 42, 0, 0, 0, 8]
        header += imageWord(count)
        func field(_ tag: Int, _ type: Int, _ count: Int, _ value: Int) {
            header += imageWord(tag) + imageWord(type) + imageLong(count)
            header += imageLong(type == 3 && count == 1 ? value << 16 : value)
        }
        field(256, 4, 1, width)
        field(257, 4, 1, height)
        field(258, 3, 4, bits)
        field(259, 3, 1, 1)
        field(262, 3, 1, 2)
        field(273, 4, 1, strip)
        field(277, 3, 1, 4)
        field(278, 4, 1, height)
        field(279, 4, 1, pixels.premultipliedRGBA.count)
        field(282, 5, 1, resolution)
        field(283, 5, 1, resolution)
        field(296, 3, 1, 2)
        field(338, 3, 1, 1)
        field(34675, 7, profile.count, profileStart)
        header += imageLong(0) + [0, 8, 0, 8, 0, 8, 0, 8]
        header += imageLong(72) + imageLong(1)
        var file = Data(capacity: strip + pixels.premultipliedRGBA.count)
        file.append(contentsOf: header)
        file.append(profile)
        if profile.count % 2 != 0 { file.append(0) }
        file.append(pixels.premultipliedRGBA)
        return file
    }
}
