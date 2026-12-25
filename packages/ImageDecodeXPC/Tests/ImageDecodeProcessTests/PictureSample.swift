import Foundation

enum PictureSample {
    private static func data(_ base64: String) -> Data { Data(base64Encoded: base64)! }
    static let jpeg = data("/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAAgAEADASIAAhEBAxEB/8QAFwABAQEBAAAAAAAAAAAAAAAAAAgJCv/EABQQAQAAAAAAAAAAAAAAAAAAAAD/xAAZAQEAAwEBAAAAAAAAAAAAAAAABwkKBgj/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwCdAEGLUwAFjAISZjwAGXgDRm9ygAOlsBVY7gAB/9k=")
    static let progressiveJPEG = data("/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wgARCAAgAEADASIAAhEBAxEB/8QAFwABAQEBAAAAAAAAAAAAAAAAAAcICf/EABkBAQADAQEAAAAAAAAAAAAAAAAGCAkFB//aAAwDAQACEAMQAAABnIgtqQLGITmOBl4aM+5gdLRVbuAf/8QAFBABAAAAAAAAAAAAAAAAAAAAUP/aAAgBAQABBQID/8QAFBEBAAAAAAAAAAAAAAAAAAAAMP/aAAgBAwEBPwEP/8QAFBEBAAAAAAAAAAAAAAAAAAAAMP/aAAgBAgEBPwEP/8QAFBABAAAAAAAAAAAAAAAAAAAAUP/aAAgBAQAGPwID/8QAFBABAAAAAAAAAAAAAAAAAAAAUP/aAAgBAQABPyED/9oADAMBAAIAAwAAABD/AP8AfQgvPP/EABQRAQAAAAAAAAAAAAAAAAAAADD/2gAIAQMBAT8QD//EABQRAQAAAAAAAAAAAAAAAAAAADD/2gAIAQIBAT8QD//EABQQAQAAAAAAAAAAAAAAAAAAAFD/2gAIAQEAAT8QA//Z")
    static let cmykJPEG = data("/9j/7gAOQWRvYmUAZAAAAAAA/9sAQwADAgIDAgIDAwMDBAMDBAUIBQUEBAUKBwcGCAwKDAwLCgsLDQ4SEA0OEQ4LCxAWEBETFBUVFQwPFxgWFBgSFBUU/8AAFAgAIABABEMRAE0RAFkRAEsRAP/EABYAAQEBAAAAAAAAAAAAAAAAAAAKCf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAOBEMATQBZAEsAAD8A1TZVMqmqYAAACVdVQAAAACqhKuAAAACVdVQAAAAAlXVUAAAACqhVQAAAACVdKuAAAACqhVQAAAAD/9k=")
    static let png = data("iVBORw0KGgoAAAANSUhEUgAAAEAAAAAgCAIAAAAt/+nTAAAAQUlEQVR42u3XwQ0AMAgDsdD9d6ZToFLJtwDyL1Rntho+cPJ5AAAAAAAAAAAAAO+qZHawt38AAAAAAAAAAAAAYGsXIJIFOy+PE98AAAAASUVORK5CYII=")
    static let palettePNG = data("iVBORw0KGgoAAAANSUhEUgAAAEAAAAAgAgMAAADf85YXAAAADFBMVEX///8A/wD/AAAAAP8XAUDqAAAAIElEQVR42mNcxQABq6E0EwMaGFkCjP9hjNHwYGBgYAAAIjcClAey1WAAAAAASUVORK5CYII=")
    static let alphaPNG = data("iVBORw0KGgoAAAANSUhEUgAAAEAAAAAgCAYAAACinX6EAAAATUlEQVR42u3XsREAIAwDMYdjcDYPW5AC/Qg6N65OTgarzmgrnwcAAAAAAAAAAAAAAAAAAH5sV2YPeVsAAAAAAAAAAAAAAAAAAAAA8LoLglIEwMpxUoQAAAAASUVORK5CYII=")
    static let longPNG = data("iVBORw0KGgoAAAANSUhEUgAAAQAAACABAQAAAADWn3RGAAABHElEQVR42u3BAQEAAACCIP+vbkhAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAHcGIF0AAcME7aMAAAAASUVORK5CYII=")
    static let largePNG = data("iVBORw0KGgoAAAANSUhEUgAAEAEAABAAAQAAAAA1GnKEAAAID0lEQVR42u3BMQEAAADCoPVPbQhfoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD4DIeAAARTvQXkAAAAASUVORK5CYII=")
    static let turnedPNG = data("iVBORw0KGgoAAAANSUhEUgAAAEAAAAAgCAIAAAAt/+nTAAAAGmVYSWZJSSoACAAAAAEAEgEDAAEAAAAIAAAAAAAAAKLCAxsAAABBSURBVHja7dfBDQAwCAOx0P13plOgUsm3APIvVGe2Gj5w8nkAAAAAAAAAAAAA76pkdrC3fwAAAAAAAAAAAABgaxcgkgU7L48T3wAAAABJRU5ErkJggg==")
    static let webP = data("UklGRoAAAABXRUJQVlA4IHQAAAAwBgCdASpAACAAPi0QhkKhoQ36AAwBYlkAMkNQX4B+AGwW8A/AD9iP6rzhmgXYD9ds77DVlr+3ggiAAP74fCfG4G1SVQp0DWbafgZOm4kUpi/U0wV5kY0/2f/a90HiPffilV3cu//I5yaECyKxFv0estUgAA==")
    static let losslessWebP = data("UklGRjgAAABXRUJQVlA4TCwAAAAvP8AHEB8gEEjeHzqN+RcQFPwf3QBGZA+ASIDEk570pIlMjej/BAyLvoJHXw==")
    static let alphaWebP = data("UklGRqAAAABXRUJQVlA4WAoAAAAQAAAAPwAAHwAAQUxQSAUAAAABKGBEBABWUDggdAAAADAGAJ0BKkAAIAA+LRCGQqGhDfoADAFiWQAyQ1BfgH4AbBbwD8AP2I/qvOGaBdgP12zvsNWWv7eCCIAA/vh8J8bgbVJVCnQNZtp+Bk6biRSmL9TTBXmRjT/Z/9r3QeI99+KVXdy7/8jnJoQLIrEW/R6y1SAA")
    static let turnedWebP = data("UklGRmwAAABXRUJQVlA4WAoAAAAYAAAAPwAAHwAAVlA4TCwAAAAvP8AHEB8gEEjeHzqN+RcQFPwf3QBGZA+ASIDEk570pIlMjej/BAyLvoJHX0VYSUYaAAAASUkqAAgAAAABABIBAwABAAAABgAAAAAAAAA=")
    static let animatedWebP = data("UklGRkIBAABXRUJQVlA4WAoAAAACAAAAPwAAHwAAQU5JTQYAAAAAAAAAAABBTk1GjAAAAAAAAAAAAD8AAB8AAGQAAAJWUDggdAAAABAGAJ0BKkAAIAA+XSSNRaOiIRv0ADgFxLIAX7jgfwD8ANhZ4B+G/66dCroF3c/Y7O+wzK5/dYK6QAD+8UuaxIN3IiIvaYCz7nooB5vW+I82+LI9A6H+4Ew4YmpVysQpXEM7rA//dC3r1SfOUR3DTd64pUAAQU5NRoIAAAAAAAAAAAA/AAAfAABkAAAAVlA4IGoAAAC0BQCdASpAACAAPmEkjkWDf9WAAADAliAM35jf4B+IGuz8A/C/8cuQC7O/sBnfYjPJjHr5ELgA/vz0A+fnm579lxmW+51h4KGgMsb7GwojymD2X/t+t83TNi+r2DagtYC2UzkV6JW4AAAA")
    static let gif = data("R0lGODdhQAAgAIEAAP///wD/AP8AAAAA/ywAAAAAQAAgAEAIxAAFCBxIsKDBgwQDKFzIsKHDhwwRSpxYEKLFiw0HaNzIsaPHjxwBiBxJsqTJkyRBqlzZEaXLlyUpypSIsabFmTgr2tzJkKVPlTCDuvxJtKXQoyRzKhXAs2mApTmd8oSKU+pOqjOt2izKdQDSrwC6FgWLVCxRskfN/kQrFKtMrTXdUoSLUe5Euhft0sQLUS9Cvn39GgT8UPBgwg0N60S8UK1PtkEds4QMU/JKyi8tA8WMUjNIzp09ewR9UvRo0iVNG0U9MiAAOw==")
    static let bmp = data("Qk1GAAAAAAAAADYAAAAoAAAAAgAAAAIAAAABABgAAAAAABAAAADEDgAAxA4AAAAAAAAAAAAAAAD/AAD/AAAAAP8AAP8AAA==")
    static let twelveBitTIFF = data("TU0AKgAAADYAD/8ABAC/8gCAB/9ADAA/9gD/8AB/8P/wAH/8AD/2AIAH/0AEAL/yAAAP/wAAAAoBAAAEAAAAAQAAAAUBAQAEAAAAAQAAAAIBAgADAAAAAwAAALQBAwADAAAAAQABAAABBgADAAAAAQACAAABEQAEAAAAAQAAAAgBFQADAAAAAQADAAABFgAEAAAAAQAAAAIBFwAEAAAAAQAAAC4BHAADAAAAAQABAAAAAAAAAAwADAAM")
    static let tiffPages = data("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")
    static let tiff = data("SUkqAAgAAAAKAAABBAABAAAAAgAAAAEBBAABAAAAAgAAAAIBAwADAAAAhgAAAAMBAwABAAAAAQAAAAYBAwABAAAAAgAAABEBBAABAAAAjAAAABUBAwABAAAAAwAAABYBBAABAAAAAgAAABcBBAABAAAADAAAABwBAwABAAAAAQAAAAAAAAAIAAgACAD/AAD/AAD/AAD/AAA=")

    static func jpeg(orientation: Int, isLittleEndian: Bool = false) -> Data {
        let order: [UInt8] = isLittleEndian ? [0x49, 0x49, 42, 0, 8, 0, 0, 0, 1, 0, 0x12, 1, 3, 0, 1, 0, 0, 0] : [0x4d, 0x4d, 0, 42, 0, 0, 0, 8, 0, 1, 1, 0x12, 0, 3, 0, 0, 0, 1]
        let value: [UInt8] = isLittleEndian ? [UInt8(orientation), 0] : [0, UInt8(orientation)]
        let parts: [[UInt8]] = [[0xff, 0xe1, 0, 34], Array("Exif".utf8), [0, 0], order, value, [0, 0, 0, 0, 0, 0]]
        return jpeg.prefix(2) + Data(parts.joined()) + jpeg.dropFirst(2)
    }

    static let unsupportedTIFF: Data = {
        var data = tiff
        data[0x36] = 2
        return data
    }()

    private static func number(_ value: Int, _ size: Int = 4) -> [UInt8] { (0 ..< size).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }

    private static func tiff(_ body: [UInt8], _ fields: [(tag: Int, count: Int, value: Int)]) -> Data {
        var file: [UInt8] = [0x49, 0x49, 42, 0]
        file += number(8 + body.count)
        file += body
        file += number(fields.count, 2)
        for field in fields {
            file += number(field.tag, 2)
            file += number([274: 3, 282: 5, 283: 5][field.tag] ?? 4, 2)
            file += number(field.count)
            file += number(field.value)
        }
        return Data(file + number(0))
    }

    static func packedTIFF(side: Int) -> Data {
        let runs: [[UInt8]] = Array(repeating: [129, 90], count: side * 3 / 128) + [[UInt8(257 - side * 3 % 128), 90]], row = Array(runs.joined())
        var body: [UInt8] = []
        for _ in 0 ..< side { body += row }
        let table = 8 + body.count
        for index in 0 ..< side { body += number(8 + index * row.count) }
        for _ in 0 ..< side { body += number(row.count) }
        return tiff(body, [(256, 1, side), (257, 1, side), (258, 1, 8), (259, 1, 32773), (262, 1, 2), (273, side, table), (277, 1, 3), (278, 1, 1), (279, side, table + side * 4)])
    }

    static func photoshop(width: Int, height: Int, isTransparent: Bool = false, orientation: Int = 1) -> Data {
        func big(_ value: Int, _ size: Int = 4) -> [UInt8] { number(value, size).reversed() }
        let exif: [UInt8] = [0x4d, 0x4d, 0, 42, 0, 0, 0, 8, 0, 1, 1, 0x12, 0, 3, 0, 0, 0, 1, 0, UInt8(orientation), 0, 0, 0, 0, 0, 0]
        let resources = Array("8BIM".utf8) + big(1058, 2) + [0, 0] + big(exif.count) + exif, layers = big(2) + big(isTransparent ? -1 : 1, 2)
        func run(_ value: UInt8, _ count: Int) -> [UInt8] { stride(from: 0, to: count, by: 128).flatMap { [UInt8(truncatingIfNeeded: 257 - min(128, count - $0)), value] } }
        let left = width / 2, white: UInt8 = isTransparent ? 128 : 255, dark: UInt8 = isTransparent ? 127 : 0
        let planes: [[(UInt8, UInt8)]] = [[(255, dark), (dark, 255)], [(dark, 255), (dark, 255)], [(dark, dark), (255, 255)], [(white, white), (white, white)]]
        let rows = planes.flatMap { plane in (0 ..< height).map { row -> [UInt8] in
            let colors = plane[row * 2 / height]
            return run(colors.0, left) + run(colors.1, width - left)
        } }
        var file = Array("8BPS".utf8) + big(1, 2) + [UInt8](repeating: 0, count: 6) + big(4, 2) + big(height) + big(width) + big(8, 2) + big(3, 2) + big(0)
        file += big(resources.count) + resources + big(layers.count) + layers + big(1, 2)
        return Data(file + rows.flatMap { big($0.count, 2) } + Array(rows.joined()))
    }

    static func faxWithoutProgress(compression: Int) -> Data {
        let codes: [UInt8] = compression == 3 ? [0x35, 0x0d, 0xcd, 0x43, 0x73, 0x50, 0xdc, 0xd4, 0x37] : [0x26, 0xa1, 0xb9, 0x35, 0x0d, 0xc9, 0xa8, 0x6e, 0x4d, 0x43, 0x72, 0x6a, 0x1b, 0x93, 0x50, 0xdc, 0x9a, 0x86, 0xe4, 0xd4, 0x37]
        let body = Array(repeatElement(codes, count: (16 << 20) / codes.count).joined())
        return tiff(body, [(256, 1, 8), (257, 1, 2), (258, 1, 1), (259, 1, compression), (262, 1, 0), (273, 1, 8), (279, 1, body.count)])
    }

    static func faxTIFF(orientation: Int) -> Data {
        let body = [204, 1, 98, 1].flatMap { number($0) }
        return tiff(body, [(256, 1, 200), (257, 1, 100), (258, 1, 1), (259, 1, 1), (262, 1, 1), (273, 1, 1 << 30), (274, 1, orientation), (279, 1, 0), (282, 1, 8), (283, 1, 16)])
    }

    private static func storedZlib(_ raw: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0x78, 0x01], offset = 0
        while offset < raw.count || out.count == 2 {
            let chunk = min(65535, raw.count - offset)
            out.append(offset + chunk >= raw.count ? 1 : 0)
            let len = UInt16(chunk), nlen = ~len
            out += [UInt8(len & 0xff), UInt8(len >> 8), UInt8(nlen & 0xff), UInt8(nlen >> 8)]
            if chunk > 0 { out += raw[offset ..< offset + chunk] }
            offset += chunk
        }
        var s1: UInt32 = 1, s2: UInt32 = 0
        for b in raw { s1 = (s1 + UInt32(b)) % 65521; s2 = (s2 + s1) % 65521 }
        let adler = (s2 << 16) | s1
        return out + [UInt8((adler >> 24) & 0xff), UInt8((adler >> 16) & 0xff), UInt8((adler >> 8) & 0xff), UInt8(adler & 0xff)]
    }

    static func floatTIFF(width: Int, height: Int, bits: Int = 32, orientation: Int = 1) -> Data {
        let bps = bits / 8, half = width / 2
        func bytes(_ value: Float) -> [UInt8] {
            if bits == 16 { return value > 0.5 ? [0x3c, 0x00] : [0x00, 0x00] }
            let u = value.bitPattern
            return [UInt8((u >> 24) & 0xff), UInt8((u >> 16) & 0xff), UInt8((u >> 8) & 0xff), UInt8(u & 0xff)]
        }
        func row(top: Bool) -> [UInt8] {
            var be: [UInt8] = []
            for x in 0 ..< width {
                let left = x < half
                let rgb: (Float, Float, Float) = top ? (left ? (1, 0, 0) : (0, 1, 0)) : (left ? (0, 0, 1) : (1, 1, 1))
                be += bytes(rgb.0) + bytes(rgb.1) + bytes(rgb.2)
            }
            let count = width * 3
            var sh = [UInt8](repeating: 0, count: be.count)
            for p in 0 ..< bps { for i in 0 ..< count { sh[p * count + i] = be[i * bps + p] } }
            for i in stride(from: sh.count - 1, through: 3, by: -1) { sh[i] = sh[i] &- sh[i - 3] }
            return sh
        }
        let topRow = row(top: true), bottomRow = row(top: false)
        var raw: [UInt8] = []
        for y in 0 ..< height { raw += y * 2 < height ? topRow : bottomRow }
        let strip = storedZlib(raw)
        let bitsOff = 8 + strip.count
        let fmtOff = bitsOff + 12
        let body = strip + number(bits) + number(bits) + number(bits) + number(3) + number(3) + number(3)
        return tiff(body, [(256, 1, width), (257, 1, height), (258, 3, bitsOff), (259, 1, 8), (262, 1, 2), (273, 1, 8), (274, 1, orientation), (277, 1, 3), (278, 1, height), (279, 1, strip.count), (317, 1, 3), (339, 3, fmtOff)])
    }

    static func uint32TIFF(width: Int, height: Int) -> Data {
        let half = width / 2
        let zero: [UInt8] = [0, 0, 0, 0], full: [UInt8] = [0xff, 0xff, 0xff, 0xff]
        func row(top: Bool) -> [UInt8] {
            var vals: [UInt32] = []
            for x in 0 ..< width {
                let left = x < half
                let rgb: (UInt32, UInt32, UInt32) = top ? (left ? (0xffff_ffff, 0, 0) : (0, 0xffff_ffff, 0)) : (left ? (0, 0, 0xffff_ffff) : (0xffff_ffff, 0xffff_ffff, 0xffff_ffff))
                vals += [rgb.0, rgb.1, rgb.2]
            }
            for i in stride(from: vals.count - 1, through: 3, by: -1) { vals[i] = vals[i] &- vals[i - 3] }
            return vals.flatMap { v in v == 0 ? zero : v == 0xffff_ffff ? full : [UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)] }
        }
        let topRow = row(top: true), bottomRow = row(top: false)
        var raw: [UInt8] = []
        for y in 0 ..< height { raw += y * 2 < height ? topRow : bottomRow }
        let strip = storedZlib(raw)
        let bitsOff = 8 + strip.count
        let fmtOff = bitsOff + 12
        let body = strip + number(32) + number(32) + number(32) + number(1) + number(1) + number(1)
        return tiff(body, [(256, 1, width), (257, 1, height), (258, 3, bitsOff), (259, 1, 8), (262, 1, 2), (273, 1, 8), (277, 1, 3), (278, 1, height), (279, 1, strip.count), (317, 1, 2), (339, 3, fmtOff)])
    }

    static func ycbcrTIFF(width: Int, height: Int) -> Data {
        let bxCount = (width + 1) / 2, byCount = (height + 1) / 2
        var raw: [UInt8] = []
        for by in 0 ..< byCount {
            let top = by * 2 < height / 2
            for bx in 0 ..< bxCount {
                let left = bx * 2 < width / 2
                let (y, cb, cr): (UInt8, UInt8, UInt8) = top ? (left ? (76, 85, 255) : (150, 44, 21)) : (left ? (29, 255, 107) : (255, 128, 128))
                raw += [y, y, y, y, cb, cr]
            }
        }
        let strip = storedZlib(raw)
        let bitsOff = 8 + strip.count
        let subOff = bitsOff + 12
        let body = strip + number(8) + number(8) + number(8) + number(2) + number(2)
        return tiff(body, [(256, 1, width), (257, 1, height), (258, 3, bitsOff), (259, 1, 8), (262, 1, 6), (273, 1, 8), (277, 1, 3), (278, 1, height), (279, 1, strip.count), (530, 2, subOff)])
    }
}
